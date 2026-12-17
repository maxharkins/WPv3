#!/usr/bin/env python3
"""Local VirtualStage server. Only the hardware child imports Micro-Manager."""
from __future__ import annotations

import argparse
import copy
import hashlib
import json
import math
import multiprocessing as mp
import os
from pathlib import Path
import queue
import selectors
import signal
import socket
import sys
import time
import uuid

VERSION = 1
MAX_FRAME = 2 * 1024 * 1024
MOVES = {"moveTo", "moveBy", "jog"}
DEFAULTS = dict(SettleTime_ms=100.0, PositionTolerance_um=1.0,
                MoveTimeout_s=30.0, StopTimeout_s=3.0,
                PositionStaleTimeout_s=1.0, PollIntervalIdle_s=0.2,
                PollIntervalMoving_s=1.0 / 15.0, MaxSampleGap_s=0.5,
                HeartbeatInterval_s=0.25, HeartbeatTimeout_s=3.0,
                ClientLeaseTimeout_s=3.0, StationaryEpsilon_um=0.05,
                SoftLimits_um=None, AllowEstimatedCompletion=False)


def finite_xy(value):
    if not isinstance(value, (list, tuple)) or len(value) != 2:
        raise ValueError("Expected two XY values")
    result = [float(v) for v in value]
    if not all(math.isfinite(v) for v in result):
        raise ValueError("XY values must be finite")
    return result


def validate_settings(settings):
    if set(settings) != set(DEFAULTS):
        raise ValueError("Unsupported settings: " + str(set(settings) - set(DEFAULTS)))
    for key in DEFAULTS:
        if key in {"SoftLimits_um", "AllowEstimatedCompletion"}:
            continue
        value = settings[key]
        if isinstance(value, bool) or not isinstance(value, (float, int)) or not math.isfinite(value) or value <= 0:
            raise ValueError(key + " must be finite and positive")
    if type(settings["AllowEstimatedCompletion"]) is not bool:
        raise ValueError("AllowEstimatedCompletion must be boolean")
    limits = settings["SoftLimits_um"]
    if limits is not None:
        if len(limits) != 2:
            raise ValueError("SoftLimits_um must be [xmin xmax; ymin ymax]")
        for row in limits:
            lo, hi = finite_xy(row)
            if lo >= hi:
                raise ValueError("Soft limit minimum must precede maximum")
    if max(settings["PollIntervalIdle_s"], settings["PollIntervalMoving_s"]) >= settings["MaxSampleGap_s"]:
        raise ValueError("Polling intervals must be below MaxSampleGap_s")
    if settings["MaxSampleGap_s"] >= settings["PositionStaleTimeout_s"]:
        raise ValueError("MaxSampleGap_s must be below PositionStaleTimeout_s")
    if settings["HeartbeatInterval_s"] >= settings["HeartbeatTimeout_s"]:
        raise ValueError("Heartbeat interval must be below timeout")


class SimulatedStage:
    """Deterministic, rate-limited XY backend. No Micro-Manager installation needed."""
    def __init__(self, config):
        self.position = finite_xy(config.get("initial_position", [0, 0]))
        self.target = self.position[:]
        self.last = time.monotonic()
        self.speed = float(config.get("simulation_speed_um_s", 200))
        if not math.isfinite(self.speed) or self.speed <= 0:
            raise ValueError("Simulation speed must be positive")
        self.comp = None
        self.stop_supported = True
        self.source = "Encoder"
        self.verified = True
        self.info = dict(Model="VirtualStage simulator", CoreVersion="simulator-1",
                         StopSupported=True, FeedbackVerified=True, JoystickObservable=False)

    def connect(self):
        self.set_comp_zero()

    def set_comp_zero(self):
        self.comp = 0
        if self.comp != 0:
            raise RuntimeError("COMPVerificationFailed")

    def read(self):
        now = time.monotonic()
        distance = math.dist(self.position, self.target)
        step = self.speed * (now - self.last)
        self.last = now
        if distance:
            ratio = min(1, step / distance)
            self.position = [a + ratio * (b - a) for a, b in zip(self.position, self.target)]
        return self.position[:], self.position != self.target, dict(Valid=False, Asserted=False)

    def move(self, target):
        self.target = target[:]

    def stop(self):
        self.read()
        self.target = self.position[:]

    def close(self):
        pass


class MicroManagerStage:
    def __init__(self, config, core=None):
        self.config = config
        if not config.get("initialization_audited_no_motion", False):
            raise ValueError("Hardware initialization must be audited for no startup motion")
        self.label = config["xy_label"]
        self.source = config.get("position_source", "Unknown")
        if self.source not in {"Encoder", "ControllerReported", "Estimated", "Unknown"}:
            raise ValueError("Invalid position_source")
        self.verified = bool(config.get("feedback_verified", False)) and self.source in {"Encoder", "ControllerReported"}
        self.stop_supported = bool(config.get("stop_supported", False))
        self.core = core
        self.info = {}
        self.dll_handles = []

    def connect(self):
        if self.core is None:
            import pymmcore
            self.core = pymmcore.CMMCore()
        c, config = self.core, self.config
        paths = [str(Path(p).resolve()) for p in config["adapter_paths"]]
        if os.name == "nt":
            self.dll_handles = [os.add_dll_directory(p) for p in paths]
        c.setDeviceAdapterSearchPaths(paths)
        c.setTimeoutMs(int(config.get("core_timeout_ms", 1000)))
        # Explicit XY/dependency device list avoids loading ScanImage-owned devices.
        for device in config["devices"]:
            c.loadDevice(device["label"], device["adapter"], device["device"])
        for prop in config.get("pre_init_properties", []):
            c.setProperty(prop["device"], prop["property"], str(prop["value"]))
        c.initializeAllDevices()
        c.setXYStageDevice(self.label)
        expected = next(d for d in config["devices"] if d["label"] == self.label)
        if c.getDeviceLibrary(self.label) != expected["adapter"] or c.getDeviceName(self.label) != expected["device"]:
            raise RuntimeError("ControllerIdentityMismatch")
        for prop in config.get("identity_properties", []):
            if c.getProperty(prop["device"], prop["property"]) != str(prop["value"]):
                raise RuntimeError("ControllerIdentityMismatch: " + prop["property"])
        self.set_comp_zero()
        self.info = dict(Model=expected["device"], Adapter=expected["adapter"],
                         CoreVersion=c.getVersionInfo(), CoreAPI=c.getAPIVersionInfo(),
                         StopSupported=self.stop_supported, FeedbackVerified=self.verified,
                         JoystickObservable=False, COMP=0)

    def set_comp_zero(self):
        prop = self.config.get("comp_property", {})
        device, name = prop.get("device", self.label), prop.get("property", "COMP")
        operation = "select COMP verification method"
        try:
            if self.config.get("comp_serial_port"):
                # Use the Core-owned port; never open a second serial connection.
                port = self.config["comp_serial_port"]
                operation = "drain serial input on " + port
                # pymmcore exposes nonblocking reads, but no purgeSerialPort.
                # Drain stale input with a bounded loop before issuing commands.
                for _ in range(32):
                    if not self.core.readFromSerialPort(port):
                        break
                else:
                    raise ValueError("serial input did not drain before COMP setup")
                operation = "send COMP,0 on " + port
                self.core.setSerialPortCommand(port, "COMP,0", "\r")
                operation = "read COMP,0 acknowledgement on " + port
                acknowledgement = self.core.getSerialPortAnswer(port, "\r").strip()
                if acknowledgement != "0":
                    raise ValueError("unexpected COMP setter response: " + acknowledgement)
                operation = "send COMP query on " + port
                self.core.setSerialPortCommand(port, "COMP", "\r")
                operation = "read COMP query response on " + port
                value = float(self.core.getSerialPortAnswer(port, "\r").strip())
            else:
                operation = "set/read COMP device property"
                self.core.setProperty(device, name, "0")
                value = float(self.core.getProperty(device, name))
            if value != 0:
                raise ValueError("readback is not zero")
        except Exception as exc:
            raise RuntimeError("COMPVerificationFailed (" + operation + "): " + str(exc)) from exc

    def read(self):
        position = finite_xy(self.core.getXYPosition(self.label))
        busy = bool(self.core.deviceBusy(self.label))
        mappings = self.config.get("limit_properties", [])
        values = {}
        for prop in mappings:
            values[prop["name"]] = self.core.getProperty(prop.get("device", self.label), prop["property"]) in [str(v) for v in prop["asserted_values"]]
        return position, busy, dict(Valid=bool(mappings), Asserted=any(values.values()), Switches=values)

    def move(self, target):
        self.core.setXYPosition(self.label, *target)

    def stop(self):
        if not self.stop_supported:
            raise RuntimeError("StopUnsupported")
        self.core.stop(self.label)

    def close(self):
        if self.core is not None:
            self.core.unloadAllDevices()
        for handle in self.dll_handles:
            handle.close()


class Engine:
    """Serialized hardware state machine. Server heartbeats run in another process."""
    def __init__(self, config, backend, emit, clock=time.monotonic):
        self.config, self.backend, self.emit, self.clock = config, backend, emit, clock
        self.travel_limits = config.get("settings", {}).get("SoftLimits_um")
        self.settings = dict(DEFAULTS, **config.get("settings", {}))
        validate_settings(self.settings)
        self.session = str(uuid.uuid4())
        self.reference = str(uuid.uuid4())  # never trust a pre-restart coordinate frame
        self.sequence = 0
        self.owner = None
        self.lease = -math.inf
        self.ledger = {}
        self.active = None
        self.deferred_moves = []
        self.dispatching_deferred = False
        self.stop_requests = []
        self.stop_reason = None
        self.stop_detail = ""
        self.stop_deadline = math.inf
        self.settle_start = None
        self.previous = None
        self.previous_time = -math.inf
        self.last_poll = -math.inf
        self.state = dict(Position=[math.nan, math.nan], TargetPosition=[math.nan, math.nan],
                          ConnectionState="Connecting", MotionState="Unknown", MotionSource="Unknown",
                          PositionValid=False, PositionSource=backend.source, CoordinateReferenceID=self.reference,
                          LastSampleTime=math.nan, LastHardwareContact=math.nan, ActiveMoveID="",
                          LimitState=dict(Valid=False, Asserted=False), LastError=None, ActiveFaults=[],
                          HardwareInfo={}, Settings=self.settings.copy(), SettingsRevision=1,
                          SettingsValid=False, Settled=False)

    def initialize(self):
        self.backend.connect()  # includes mandatory COMP=0 with readback
        self.state.update(ConnectionState="Ready", HardwareInfo=dict(self.backend.info, HardwareProcessID=os.getpid(),
                          ConfigurationFingerprint=hashlib.sha256(json.dumps(self.config, sort_keys=True).encode()).hexdigest()))
        self.state["SettingsValid"] = self.settings_valid()
        self.poll()

    def limits_valid(self, limits):
        return (limits is not None and self.travel_limits is not None and
                all(outer[0] <= inner[0] < inner[1] <= outer[1]
                    for inner, outer in zip(limits, self.travel_limits)))

    def settings_valid(self):
        return (self.limits_valid(self.settings["SoftLimits_um"]) and
                bool(self.config.get("travel_limits_verified", False)) and
                (self.backend.verified or (self.backend.source == "Estimated" and self.settings["AllowEstimatedCompletion"])))

    def snapshot(self, kind="Snapshot", **fields):
        self.sequence += 1
        return dict(Type=kind, SessionID=self.session, SequenceNumber=self.sequence,
                    OwnerClientID=self.owner or "", State=copy.deepcopy(self.state), **fields)

    def publish(self):
        self.emit(self.snapshot())

    def reject(self, e, code, message=""):
        if not message:
            message = (f"XY command validation check failed at Engine.command: {code}; "
                       f"motion={self.state['MotionState']}, active move={self.state['ActiveMoveID']}, "
                       f"position={self.state['Position']} (state/validation check, no timeout)")
        self.finish(e, "Rejected", code, message)

    def finish(self, e, status, code, message=""):
        now = self.clock()
        entry = self.ledger[e["CommandID"]]
        if entry.get("result"):
            return
        result = dict(CommandID=e["CommandID"], SessionID=self.session, CommandType=e["CommandType"],
                      Status=status, Code=code, Message=message, TargetPosition=entry.get("target", [math.nan, math.nan]),
                      FinalPosition=self.state["Position"][:], PositionValid=self.state["PositionValid"],
                      PositionSource=self.backend.source,
                      CompletionQuality=("Verified" if self.backend.verified else "EstimatedCompletion") if status == "Succeeded" else "None",
                      FinalMotionCertainty="Stationary" if self.state["Settled"] and self.backend.verified else "Unknown",
                      SettingsRevision=self.state["SettingsRevision"], StartTime=entry["start"], EndTime=now)
        response = self.snapshot("Result", CommandID=e["CommandID"], ClientID=e["ClientID"], Result=result)
        entry["result"] = response
        self.emit(response)

    def accept(self, e):
        response = self.snapshot("Accepted", CommandID=e["CommandID"], ClientID=e["ClientID"])
        self.ledger[e["CommandID"]]["accepted"] = response
        self.emit(response)

    def command(self, e, _dequeued=False):
        command = e.get("CommandType")
        if command in {"stop", "disconnect", "shutdown", "clientGone"} and e.get("ClientID") == self.owner and (command == "clientGone" or e.get("SessionID") == self.session):
            self.cancel_deferred("AcquisitionQueueCancelled")
        if command == "clientGone":
            if e.get("ClientID") == self.owner:
                if self.active or self.state["MotionState"] not in {"Idle", "Unknown"}:
                    self.begin_stop("LeaseExpired", "XY client connection check failed at Engine.command(clientGone): controlling socket closed (event check, no timeout)")
                self.owner = None
                self.publish()
            return
        if command == "lease":
            if e.get("ClientID") == self.owner:
                self.lease = e.get("_ReceivedAt", self.clock())
            return
        if command == "ackResult":
            if e.get("ClientID") == self.owner and e.get("SessionID") == self.session:
                entry = self.ledger.get(e.get("CommandID"))
                if entry:
                    entry["acked"] = True
            return
        # Malformed envelopes cannot reach hardware.
        uuid.UUID(e["CommandID"])
        if e.get("ProtocolVersion") != VERSION or not isinstance(e.get("ClientID"), str):
            raise ValueError("Invalid command envelope")
        fingerprint = json.dumps({k: v for k, v in e.items() if k != "_ReceivedAt"}, sort_keys=True, allow_nan=False)
        entry = self.ledger.get(e["CommandID"])
        if entry and not _dequeued:
            if entry["fingerprint"] != fingerprint:
                raise ValueError("CommandID reused with different payload")
            for field in ("handshake", "accepted", "result"):
                if entry.get(field):
                    self.emit(copy.deepcopy(entry[field]))
            return
        if not _dequeued and len(self.ledger) >= 10000:
            raise ValueError("Session command ledger full; reconnect with a fresh worker session")
        if not _dequeued:
            self.ledger[e["CommandID"]] = dict(envelope=e, fingerprint=fingerprint, start=self.clock())
        queued_age = self.clock() - e.get("_ReceivedAt", self.clock())
        if not _dequeued and queued_age > self.settings["ClientLeaseTimeout_s"]:
            self.reject(e, "ClientLeaseExpired", f"XY queued command lease check failed at Engine.command: elapsed {queued_age:.3f} s > timeout {self.settings['ClientLeaseTimeout_s']:.3f} s")
            return
        if command == "connect":
            if self.owner not in (None, e["ClientID"]):
                self.reject(e, "OwnedByAnotherClient")
                return
            if self.state["ConnectionState"] not in {"Ready", "Disconnected"}:
                fault = self.state["LastError"] or {}
                self.reject(e, fault.get("Code", "HardwareUnavailable"), fault.get("Message", ""))
                return
            # Reapply and verify COMP on every connect, including reattachments.
            try:
                self.backend.set_comp_zero()
            except Exception as exc:
                self.fail("COMPVerificationFailed", str(exc))
                self.reject(e, "COMPVerificationFailed", str(exc))
                return
            self.state["ConnectionState"] = "Ready"
            self.poll()
            self.owner, self.lease = e["ClientID"], e.get("_ReceivedAt", self.clock())
            response = self.snapshot("Handshake", CommandID=e["CommandID"], ClientID=e["ClientID"], Validated=True, ProtocolVersion=VERSION)
            self.ledger[e["CommandID"]]["handshake"] = response
            self.emit(response)
            for known in e.get("Payload", {}).get("KnownCommandIDs", []):
                prior = self.ledger.get(known)
                if not prior or prior is self.ledger[e["CommandID"]] or prior["envelope"]["ClientID"] != self.owner:
                    continue
                if prior.get("accepted"):
                    self.emit(copy.deepcopy(prior["accepted"]))
                if prior.get("result") and not prior.get("acked"):
                    self.emit(copy.deepcopy(prior["result"]))
            return
        if e.get("SessionID") != self.session:
            self.reject(e, "SessionChanged")
            return
        if e["ClientID"] != self.owner:
            self.reject(e, "NotOwner")
            return
        if not _dequeued:
            self.lease = e.get("_ReceivedAt", self.clock())
        if command in MOVES:
            if (self.active or self.state["MotionState"] != "Idle") and e.get("Payload", {}).get("QueueDuringAcquisition"):
                if len(self.deferred_moves)>=128:
                    self.reject(e,"AcquisitionQueueFull")
                else:
                    self.deferred_moves.append(e)
                return
            if self.active or self.state["MotionState"] != "Idle":
                self.reject(e, "Busy")
                return
            if not self.settings_valid() or not self.state["PositionValid"] or self.state["ActiveFaults"]:
                self.reject(e, "NotReady")
                return
            if e.get("SettingsRevision") != self.state["SettingsRevision"]:
                self.reject(e, "SettingsChanged")
                return
            self.poll()  # relative targets always resolve against fresh worker feedback
            if self.state["MotionState"] != "Idle" or not self.state["PositionValid"] or self.state["LimitState"]["Asserted"]:
                self.reject(e, "NotReady")
                return
            payload = e.get("Payload", {})
            target = finite_xy(payload["Position"] if command == "moveTo" else
                               [a + b for a, b in zip(self.state["Position"], finite_xy(payload["Delta"]))])
            if not self.within_limits(target) or not self.within_limits(self.state["Position"]):
                self.reject(e, "SoftLimit")
                return
            self.active = e
            self.ledger[e["CommandID"]]["target"] = target
            self.deadline = self.clock() + self.settings["MoveTimeout_s"]
            self.settle_start = None
            self.state.update(TargetPosition=target, ActiveMoveID=e["CommandID"], MotionState="Moving", MotionSource="Command", Settled=False)
            self.accept(e)
            self.backend.move(target)
        elif command in {"stop", "disconnect"}:
            if not self.backend.stop_supported and (self.active or self.state["MotionState"] != "Idle"):
                self.reject(e, "Unsupported")
                return
            self.accept(e)
            self.stop_requests.append(e)
            self.begin_stop("Cancelled")
        elif command == "refresh":
            self.accept(e)
            self.poll()
            self.finish(e, "Succeeded", "Refreshed")
        elif command == "configure":
            if self.active or self.state["MotionState"] != "Idle":
                self.reject(e, "Busy")
                return
            updated = dict(self.settings, **e.get("Payload", {}))
            try:
                validate_settings(updated)
                if not self.limits_valid(updated["SoftLimits_um"]):
                    raise ValueError("Soft limits cannot exceed verified travel bounds")
            except (TypeError, ValueError) as exc:
                self.reject(e, "InvalidSettings", str(exc))
                return
            if e.get("SettingsRevision") != self.state["SettingsRevision"]:
                self.reject(e, "SettingsChanged")
                return
            self.accept(e)
            self.settings = updated
            self.state.update(Settings=updated.copy(), SettingsRevision=self.state["SettingsRevision"] + 1,
                              SettingsValid=self.settings_valid())
            self.finish(e, "Succeeded", "Configured")
        else:
            self.reject(e, "UnsupportedCommand")

    def within_limits(self, position):
        limits = self.settings["SoftLimits_um"]
        return limits is not None and all(lo <= p <= hi for p, (lo, hi) in zip(position, limits))

    def cancel_deferred(self, reason):
        queued, self.deferred_moves = self.deferred_moves, []
        for request in queued:
            self.reject(request, reason, "Queued XY acquisition move discarded; no motion replay")

    def begin_stop(self, reason, detail=""):
        if self.state["MotionState"] == "Stopping":
            return
        self.cancel_deferred("AcquisitionQueueCancelled")
        self.stop_reason = reason
        self.stop_detail = detail
        self.stop_deadline = self.clock() + self.settings["StopTimeout_s"]
        self.state.update(MotionState="Stopping", Settled=False)
        self.settle_start = None
        self.publish()
        if self.backend.stop_supported:
            self.backend.stop()
        elif self.active:
            self.fail("StopUnsupported", "Cannot stop active hardware")

    def fail(self, code, message):
        self.cancel_deferred(code)
        self.state.update(ConnectionState="Reconnecting", MotionState="Unknown", MotionSource="Unknown",
                          PositionValid=False, Settled=False, LastError=dict(Code=code, Message=message),
                          ActiveFaults=[dict(Code=code, Message=message)], ActiveMoveID="")
        self.publish()
        if self.active:
            self.finish(self.active, "UnknownOutcome", code, message)
            self.active = None
        for e in self.stop_requests:
            self.finish(e, "UnknownOutcome", code, message)
        self.stop_requests.clear()
        self.owner = None

    def poll(self):
        started = self.clock()
        pos, busy, limits = self.backend.read()
        now = self.clock()
        if now - started > self.settings["PositionStaleTimeout_s"]:
            raise RuntimeError(f"StaleHardwareRead: XY hardware read check failed at Engine.poll: elapsed {now-started:.3f} s > timeout {self.settings['PositionStaleTimeout_s']:.3f} s")
        sample_gap = now - self.previous_time
        stationary = self.previous is not None and max(abs(a-b) for a, b in zip(pos, self.previous)) <= self.settings["StationaryEpsilon_um"]
        self.state.update(Position=pos, PositionValid=self.backend.source != "Unknown",
                          LastSampleTime=started, LastHardwareContact=now, LimitState=limits)
        self.last_poll = now
        if self.active and (limits["Asserted"] or not self.within_limits(pos)):
            self.begin_stop("LimitHit")
        if self.active and now >= self.deadline and self.state["MotionState"] != "Stopping":
            self.begin_stop("TimedOut", f"XY move deadline check failed at Engine.poll: elapsed {now-self.deadline+self.settings['MoveTimeout_s']:.3f} s >= timeout {self.settings['MoveTimeout_s']:.3f} s; busy={busy}, position={pos}, target={self.state['TargetPosition']}, tolerance={self.settings['PositionTolerance_um']} um per axis")
        if self.owner and now - self.lease >= self.settings["ClientLeaseTimeout_s"]:
            if self.active or busy or self.state["MotionState"] not in {"Idle", "Unknown"}:
                self.begin_stop("LeaseExpired", f"XY moving-client lease check failed at Engine.poll: elapsed {now-self.lease:.3f} s >= timeout {self.settings['ClientLeaseTimeout_s']:.3f} s")
                self.owner = None
            # Stationary ownership follows the live TCP connection. MATLAB
            # can be busy with finite DAQ output without surrendering XY.
        stopping = self.state["MotionState"] == "Stopping"
        at_target = not self.active or all(abs(a-b) <= self.settings["PositionTolerance_um"] for a, b in zip(pos, self.state["TargetPosition"]))
        completion_allowed = self.backend.verified or (self.backend.source == "Estimated" and self.settings["AllowEstimatedCompletion"])
        qualifying = (not busy and (stationary if stopping or not self.active else at_target)
                      and (completion_allowed if stopping or self.active else True))
        if sample_gap > self.settings["MaxSampleGap_s"]:
            self.settle_start = None
        if qualifying:
            if self.settle_start is None:
                self.settle_start = now
                if not stopping:
                    self.state["MotionState"] = "Settling"
            elif now - self.settle_start >= self.settings["SettleTime_ms"] / 1000:
                self.state.update(MotionState="Idle", Settled=True, MotionSource="None", ActiveMoveID="")
                if self.active:
                    status = "Succeeded" if not stopping else {"TimedOut":"TimedOut", "LimitHit":"Failed"}.get(self.stop_reason, "Cancelled")
                    self.finish(self.active, status, self.stop_reason if stopping else "Reached", self.stop_detail if stopping else "")
                    self.active = None
                requests, self.stop_requests = self.stop_requests, []
                for e in requests:
                    if e["CommandType"] == "disconnect":
                        self.state["ConnectionState"] = "Disconnected"
                        self.owner = None
                    self.finish(e, "Succeeded", "Stopped")
        else:
            self.settle_start = None
            if not stopping:
                self.state.update(MotionState="Moving", MotionSource="Command" if self.active else "External", Settled=False)
        if stopping and self.clock() >= self.stop_deadline and self.state["MotionState"] != "Idle":
            self.fail("StopTimedOut", f"XY stop verification check failed at Engine.poll: elapsed {self.clock()-self.stop_deadline+self.settings['StopTimeout_s']:.3f} s >= timeout {self.settings['StopTimeout_s']:.3f} s. Original trigger: {self.stop_reason}. {self.stop_detail}")
        self.previous, self.previous_time = pos[:], now
        self.publish()
        if not self.active and self.state["MotionState"] == "Idle" and self.deferred_moves and not self.dispatching_deferred:
            self.dispatching_deferred=True
            try:
                self.command(self.deferred_moves.pop(0), _dequeued=True)
            finally:
                self.dispatching_deferred=False


def hardware_process(config, incoming, outgoing):
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    backend = SimulatedStage(config) if config.get("simulate") else MicroManagerStage(config)
    engine = Engine(config, backend, outgoing.put)
    retry_at = 0
    try:
        while True:
            try:
                if engine.state["ConnectionState"] in {"Connecting", "Reconnecting"}:
                    if time.monotonic() >= retry_at:
                        try:
                            backend.close()
                        except Exception:
                            pass
                        backend = SimulatedStage(config) if config.get("simulate") else MicroManagerStage(config)
                        engine = Engine(config, backend, outgoing.put)
                        engine.initialize()
                    else:
                        try:
                            request = incoming.get(timeout=0.02)
                        except queue.Empty:
                            continue
                        if request.get("CommandType") == "shutdown":
                            return
                        if request.get("CommandType") == "connect":
                            engine.command(request)
                        continue
                batch = []
                for _ in range(512):
                    try:
                        batch.append(incoming.get_nowait())
                    except queue.Empty:
                        break
                batch.sort(key=lambda e: 0 if e.get("CommandType") in {"stop", "disconnect", "shutdown", "clientGone"} else 1 if e.get("CommandType") == "lease" else 2)
                for command in batch:
                    if command.get("CommandType") == "shutdown":
                        engine.begin_stop("LeaseExpired")
                        deadline = time.monotonic() + engine.settings["StopTimeout_s"]
                        while engine.state["MotionState"] == "Stopping" and time.monotonic() < deadline:
                            engine.poll()
                            time.sleep(0.01)
                        return
                    try:
                        engine.command(command)
                    except (ValueError, KeyError, TypeError) as exc:
                        entry = engine.ledger.get(command.get("CommandID"))
                        if entry and not entry.get("accepted"):
                            engine.reject(command, "InvalidCommand", str(exc))
                        else:
                            raise
                interval = engine.settings["PollIntervalIdle_s"] if engine.state["MotionState"] == "Idle" else engine.settings["PollIntervalMoving_s"]
                if time.monotonic() - engine.last_poll >= interval:
                    engine.poll()
                time.sleep(0.002)
            except Exception as exc:
                engine.fail("COMPVerificationFailed" if "COMPVerificationFailed" in str(exc) else "HardwareError", str(exc))
                retry_at = time.monotonic() + 1.0
    finally:
        try:
            backend.stop()
        except Exception:
            pass
        backend.close()


def clean_json(value):
    if isinstance(value, float) and not math.isfinite(value):
        return None
    if isinstance(value, dict):
        return {k: clean_json(v) for k, v in value.items()}
    if isinstance(value, (list, tuple)):
        return [clean_json(v) for v in value]
    return value


def encode(value):
    return (json.dumps(clean_json(value), separators=(",", ":"), allow_nan=False) + "\n").encode("utf-8")


def stamp(message):
    message = copy.deepcopy(message)
    if "State" in message:
        sample = message["State"].get("LastSampleTime")
        message["SampleAge_s"] = max(0, time.monotonic() - sample) if isinstance(sample, (float, int)) and math.isfinite(sample) else None
        # MATLAB overwrites this with the measured round-trip upper bound.
        message["TransportDelayBound_s"] = None
    return message


def serve(config, port):
    token = config.get("token", "")
    if len(token) < 16:
        raise ValueError("Set a shared token of at least 16 characters")
    context = mp.get_context("spawn")
    incoming, outgoing = context.Queue(512), context.Queue(4096)
    process = context.Process(target=hardware_process, args=(config, incoming, outgoing), daemon=True)
    selector = selectors.DefaultSelector()
    listener = socket.socket()
    listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    listener.bind(("127.0.0.1", port))
    listener.listen(4)
    listener.setblocking(False)
    selector.register(listener, selectors.EVENT_READ)
    process.start()
    client, client_id, rx, tx = None, None, bytearray(), bytearray()
    pending, latest, heartbeat, next_heartbeat = [], None, 0, 0.0
    print(json.dumps(dict(Ready=True, Host="127.0.0.1", Port=listener.getsockname()[1])), flush=True)

    def close_client():
        nonlocal client, client_id, rx, tx, pending
        if client is not None:
            if client_id:
                try:
                    incoming.put_nowait(dict(CommandType="clientGone", ClientID=client_id))
                except (queue.Full, OSError, ValueError):
                    pass
            selector.unregister(client)
            client.close()
        client, client_id, rx, tx, pending = None, None, bytearray(), bytearray(), []

    try:
        while True:
            for _ in range(512):
                try:
                    message = outgoing.get_nowait()
                except queue.Empty:
                    break
                if "State" in message and (latest is None or message["SessionID"] != latest["SessionID"] or message["SequenceNumber"] > latest["SequenceNumber"]):
                    latest = message
                if message["Type"] != "Snapshot" and client is not None and message.get("ClientID", client_id) == client_id:
                    pending.append(message)
            now = time.monotonic()
            if latest and now >= next_heartbeat:
                heartbeat += 1
                pending.append(dict(Type="Heartbeat", SessionID=latest["SessionID"], Counter=heartbeat)) if client else None
                next_heartbeat = now + latest["State"]["Settings"]["HeartbeatInterval_s"]
            if len(pending) > 2048 or len(tx) > MAX_FRAME * 2:
                close_client()  # lease expires; ledger stays in hardware process
            for key, mask in selector.select(0.01):
                if key.fileobj is listener:
                    sock, _ = listener.accept()
                    if client is not None:
                        sock.close()
                        continue
                    client = sock
                    client.setblocking(False)
                    selector.register(client, selectors.EVENT_READ)
                    continue
                try:
                    if mask & selectors.EVENT_WRITE and tx:
                        count = client.send(tx)
                        del tx[:count]
                    if mask & selectors.EVENT_READ:
                        chunk = client.recv(65536)
                        if not chunk:
                            close_client()
                            continue
                        rx.extend(chunk)
                        if len(rx) > MAX_FRAME:
                            raise ValueError("Frame too large")
                        while b"\n" in rx:
                            line, _, rest = rx.partition(b"\n")
                            rx = bytearray(rest)
                            packet = json.loads(line)
                            if packet.get("Token") != token:
                                raise ValueError("Invalid token")
                            request = packet["Message"]
                            requested_client = request.get("ClientID")
                            if not isinstance(requested_client, str) or (client_id and client_id != requested_client):
                                raise ValueError("Client identity changed")
                            client_id = requested_client
                            if request.get("Type") == "Sync":
                                incoming.put_nowait(dict(CommandType="lease", ClientID=client_id, _ReceivedAt=time.monotonic()))
                                messages, pending = pending, []
                                if latest:
                                    snapshot = copy.deepcopy(latest)
                                    snapshot["Type"] = "Snapshot"
                                    for name in ("CommandID", "Result", "Validated", "ProtocolVersion"):
                                        snapshot.pop(name, None)
                                    messages.append(snapshot)
                                tx.extend(encode(dict(Type="Sync", Nonce=request["Nonce"], Messages=[stamp(m) for m in messages])))
                            else:
                                request["_ReceivedAt"] = time.monotonic()
                                incoming.put_nowait(request)
                    if client is not None:
                        selector.modify(client, selectors.EVENT_READ | (selectors.EVENT_WRITE if tx else 0))
                except (OSError, ValueError, KeyError, TypeError, queue.Full):
                    close_client()
            if not process.is_alive():
                # No stale heartbeat can represent a dead hardware process.
                latest = None
                close_client()
                process.join()
                incoming.close()
                outgoing.close()
                # New IPC queues exclude all requests from the previous actor.
                incoming, outgoing = context.Queue(512), context.Queue(4096)
                process = context.Process(target=hardware_process, args=(config, incoming, outgoing), daemon=True)
                process.start()
    finally:
        close_client()
        listener.close()
        selector.close()
        try:
            incoming.put_nowait(dict(CommandType="shutdown"))
        except queue.Full:
            pass
        process.join(timeout=DEFAULTS["StopTimeout_s"] + 2)
        if process.is_alive():
            process.terminate()
            process.join(timeout=1)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", required=True, type=Path)
    parser.add_argument("--port", type=int, default=48231)
    args = parser.parse_args()
    config = json.loads(args.config.read_text())
    if not config.get("simulate") and not config.get("initialization_audited_no_motion", False):
        parser.error("Audit XY/dependency initialization for no startup motion, then set initialization_audited_no_motion=true")
    def terminate(signum, frame):
        raise SystemExit(0)
    signal.signal(signal.SIGTERM, terminate)
    signal.signal(signal.SIGINT, terminate)
    validate_settings(dict(DEFAULTS, **config.get("settings", {})))
    serve(config, args.port)


if __name__ == "__main__":
    main()
