"""Independent stage adapters for the standalone owner; never imported by MATLAB.

XY runs in an isolated process so a blocked Micro-Manager call cannot block Z
or transport. Z uses the existing checked Scientifica worker. No adapter homes,
zeros, changes speed, retries a move, or interrupts an active XY move.
"""
import json
import math
import multiprocessing as mp
from pathlib import Path
import queue
import subprocess
import sys
import threading
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "movement" / "virtualstage" / "worker"))
from stage_worker import MicroManagerStage, SimulatedStage, DEFAULTS, validate_settings


def _xy_process(config, requests, events):
    backend = None
    try:
        settings = {**DEFAULTS, **config.get("settings", {})}
        validate_settings(settings)
        if not config.get("simulate") and not config.get("travel_limits_verified"):
            raise ValueError("XY travel limits have not been verified")
        backend = SimulatedStage(config) if config.get("simulate") else MicroManagerStage(config)
        backend.connect()
        if not backend.verified:
            raise ValueError("XY feedback cannot establish arrival")
        active, target, stable, previous, deadline = 0, None, None, None, 0
        initial = True
        while True:
            try:
                request = requests.get(timeout=.01)
            except queue.Empty:
                request = None
            if request:
                if request["op"] == "close":
                    if active:
                        raise ValueError("Cannot release XY while its move is unresolved")
                    return
                if request["op"] != "move" or active:
                    raise ValueError("XY command rejected; a move is already active")
                position = request["target"]
                limits = settings["SoftLimits_um"]
                if limits is None or any(not math.isfinite(v) or not limits[i][0] <= v <= limits[i][1]
                                         for i, v in enumerate(position)):
                    raise ValueError("XY target outside commissioned envelope")
                active, target, stable = request["id"], position, None
                deadline = time.monotonic() + settings["MoveTimeout_s"]
                backend.move(target)
            began = time.monotonic()
            position, busy, limits = backend.read()
            now = time.monotonic()
            if now - began > settings["PositionStaleTimeout_s"]:
                raise ValueError("XY read exceeded its freshness budget")
            if initial and busy:
                raise ValueError("XY moving at startup")
            initial = False
            if limits["Asserted"]:
                raise ValueError("XY hardware limit asserted")
            physical_limits = settings["SoftLimits_um"]
            if physical_limits and any(not physical_limits[i][0] <= v <= physical_limits[i][1] for i, v in enumerate(position)):
                raise ValueError("XY feedback outside commissioned envelope")
            complete = 0
            if active:
                if now >= deadline:
                    raise ValueError("XY move timed out; active XY is allowed to finish, no new move is dispatched")
                at_target = all(abs(a-b) <= settings["PositionTolerance_um"] for a,b in zip(position,target))
                stationary = previous is not None and all(abs(a-b) <= settings["StationaryEpsilon_um"] for a,b in zip(position,previous))
                if not busy and at_target and stationary:
                    stable = now if stable is None else stable
                    if now - stable >= settings["SettleTime_ms"] / 1000:
                        complete, active = active, 0
                else:
                    stable = None
            previous = position[:]
            event = dict(position=position, measured=began, moving=bool(busy or active), complete=complete,
                         ready=True, fault="", info=backend.info)
            try:
                events.put_nowait(event)
            except queue.Full:
                # Lost completion cannot authorize motion/exposure. The owner
                # will latch a stale-adapter fault rather than infer success.
                raise ValueError("XY owner stopped draining its bounded event queue")
    except BaseException as error:
        try:
            events.put(dict(fault=str(error), ready=False), timeout=.1)
        except queue.Full:
            pass
    finally:
        if backend is not None:
            backend.close()


class XYDevice:
    def __init__(self, config):
        context = mp.get_context("spawn")
        self.requests = context.Queue(8)
        self.events = context.Queue(64)
        self.process = context.Process(target=_xy_process, args=(config,self.requests,self.events), daemon=True)
        self.state = dict(ready=False, fault="", moving=False, position=[0,0], measured=0, complete=0)
        self.completed = 0
        self.process.start()

    def poll(self):
        for _ in range(64):
            try:
                event = self.events.get_nowait()
            except queue.Empty:
                break
            if event.get("complete"):
                self.completed = event["complete"]
            self.state.update(event)
        if not self.process.is_alive() and not self.state["fault"]:
            self.state.update(ready=False, fault="XY adapter process exited")
        return self.state

    def move(self, move_id, target):
        self.requests.put_nowait(dict(op="move", id=move_id, target=target))
        self.state["moving"] = True

    def close(self):
        if self.process.is_alive():
            self.requests.put_nowait(dict(op="close"))
            self.process.join(timeout=3)
        if self.process.is_alive():
            raise RuntimeError("XY adapter did not close; its motion/connection remains unresolved")


class ZDevice:
    def __init__(self, configuration):
        self.config = json.loads(Path(configuration).read_text(encoding="utf-8-sig"))
        script = ROOT / "movement" / "zfast" / "wpZWorker.ps1"
        self.started = time.monotonic()
        self.process = subprocess.Popen(["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
                                         "-File", str(script), "-Config", str(configuration)],
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                        text=True, bufsize=1, creationflags=getattr(subprocess,"CREATE_NO_WINDOW",0))
        self.lock = threading.Lock()
        self.state = dict(ready=False, fault="", moving=False, position=0, measured=0)
        self.requests = {}
        self.sequence = self.completed = 0
        self.epoch_lower = None
        self.epoch_time = self.started
        self.next_sample = 0
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()
        self.active = 0

    def _read(self):
        try:
            for line in self.process.stdout:
                if len(line)>4096:
                    raise ValueError("Oversized Z reply")
                message = json.loads(line)
                if message.get("protocol")!=3:
                    raise ValueError("Unsupported Z worker protocol")
                now = time.monotonic()
                with self.lock:
                    correlation = message.get("sampleId") or message.get("id")
                    sent = self.requests.get(correlation)
                    request_ms = message.get("requestMs",-1)
                    if sent is not None and request_ms >= 0:
                        # Request arrival is after local send. Keep a conservative
                        # epoch lower bound; buffered replies never become fresh
                        # merely because they were received now.
                        lower = sent-request_ms/1000-.002
                        if self.epoch_lower is None or now-self.epoch_time>2 or lower>self.epoch_lower:
                            self.epoch_lower, self.epoch_time = lower, sent
                    if message.get("state") in {"fault","rejected"}:
                        self.state.update(ready=False,fault=message.get("detail","Unknown Z fault"))
                    if message.get("position") is not None and self.epoch_lower is not None:
                        measured = self.epoch_lower+message["positionMs"]/1000-(now-self.epoch_time)*.001
                        self.state.update(position=message["position"][2]/100, measured=measured,
                                          moving=bool(message["moving"]),ready=not self.state["fault"])
                    if message.get("state") in {"complete","stopped"}:
                        self.completed=message["id"]
                    if message.get("state")=="stopAck":
                        self.completed=max(self.completed,message.get("sampleId",0))
        except BaseException as error:
            with self.lock:
                self.state.update(ready=False,fault=str(error))
        finally:
            with self.lock:
                if not self.state["fault"]:
                    self.state.update(ready=False,fault="Z worker pipe closed")

    def _send(self, op, **fields):
        with self.lock:
            self.sequence += 1
            request = dict(op=op,id=self.sequence,**fields)
            self.requests[self.sequence] = time.monotonic()
            if len(self.requests)>128:
                del self.requests[min(self.requests)]
        self.process.stdin.write(json.dumps(request,separators=(",", ":"))+"\n")
        self.process.stdin.flush()
        return self.sequence

    def poll(self):
        if time.monotonic() >= self.next_sample and self.process.poll() is None:
            self._send("sample")
            self.next_sample = time.monotonic()+.5
        with self.lock:
            result = self.state.copy()
        if self.process.poll() is not None:
            result.update(ready=False, fault=result["fault"] or "Z worker exited")
        return result

    def move(self, target):
        raw = round(target*100)
        if not math.isfinite(target) or not self.config["minSteps"] <= raw <= self.config["maxSteps"]:
            raise ValueError("Z target outside commissioned envelope")
        self.active = self._send("move",z=raw,queue=True)
        with self.lock:
            self.state["moving"] = True
        return self.active

    def stop(self):
        return self._send("stop")

    def close(self):
        if self.process.poll() is None:
            self.process.stdin.write("close\n")
            self.process.stdin.flush()
            self.process.wait(timeout=3)
        self.reader.join(timeout=1)
        self.process.stdin.close(); self.process.stdout.close(); self.process.stderr.close()
