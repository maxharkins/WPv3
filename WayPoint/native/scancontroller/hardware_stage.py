"""Standalone XY/Z owner. Hardware is opened only by an explicit CLI invocation.

Use --simulate for adapter commissioning without devices. Hardware requires
ScanImage's Z worker and the previous XY worker to have released their ports.
Positions/targets are controller microns; job/session transforms remain separate.
"""
import argparse
import json
import math
from pathlib import Path
import socket
import threading
import time
import uuid
from stage_devices import ROOT, XYDevice, ZDevice


def integer(m, key):
    value=m[key]
    if type(value) is not int or not 0<=value<2**63:
        raise ValueError("Invalid integer: "+key)
    return value


def number(m, key):
    value=m[key]
    if type(value) not in (int,float) or not math.isfinite(value):
        raise ValueError("Invalid number: "+key)
    return value


class StageOwner:
    def __init__(self, xy_config, z_config):
        z_mode=json.loads(Path(z_config).read_text(encoding="utf-8-sig"))["mode"]
        if bool(xy_config.get("simulate")) != (z_mode=="simulator"):
            raise ValueError("Mixed simulated/physical axes are not supported")
        self.xy=XYDevice(xy_config)
        self.xy_limits=xy_config.get("settings",{}).get("SoftLimits_um")
        try:
            self.z=ZDevice(z_config)
        except BaseException:
            self.xy.close()
            raise
        self.mode="device-simulation" if xy_config.get("simulate") and self.z.config["mode"]=="simulator" else "hardware"
        self.lock=threading.Lock()
        self.session=str(uuid.uuid4())
        self.reference=self.session+"-controller-microns"
        self.owner=None
        self.run=""
        self.current=None
        self.dispatch=0
        self.fault=""
        self.a,self.b=self.xy.state.copy(),self.z.state.copy()

    def poll(self):
        try:
            a,b=self.xy.poll().copy(),self.z.poll()
            with self.lock:
                self.a,self.b=a,b
                if a["fault"] or b["fault"]:
                    self.fault=self.fault or a["fault"] or b["fault"]
        except BaseException as error:
            with self.lock:
                self.fault=self.fault or str(error)

    def ready(self):
        return not self.fault and self.a["ready"] and self.b["ready"] and all(
            0<=time.monotonic()-s["measured"]<1 for s in (self.a,self.b))

    def settled(self):
        if self.current is None:
            return not self.a["moving"],not self.b["moving"]
        return ((not self.current["xyID"] or self.xy.completed==self.current["xyID"]) and not self.a["moving"],
                self.z.completed==self.current["zID"] and not self.b["moving"])

    def base(self):
        return dict(v=1,ok=True,mode=self.mode,session=self.session,reference=self.reference,ready=self.ready())

    def _dispatch(self, m):
        if not self.ready() or not all(self.settled()):
            raise ValueError("Fresh verified stage standstill is required")
        axes=m["axes"]
        if axes not in ("xyz","z"):
            raise ValueError("Unsupported axes")
        x,y,z=(number(m,k) for k in ("x","y","z"))
        if axes=="xyz" and (self.xy_limits is None or any(
                not self.xy_limits[i][0]<=value<=self.xy_limits[i][1] for i,value in enumerate((x,y)))):
            raise ValueError("XY target outside commissioned envelope")
        raw=round(z*100)
        if not self.z.config["minSteps"]<=raw<=self.z.config["maxSteps"] or abs(raw-round(self.b["position"]*100))>self.z.config["maxMoveSteps"]:
            raise ValueError("Z target outside commissioned envelope or move span")
        self.dispatch+=1
        # Record intent before either dispatch. Partial dispatch is ambiguous,
        # faults the owner and is never retried automatically.
        self.current=dict(move=integer(m,"move"),layer=integer(m,"layer"),attempt=integer(m,"attempt"),
                          axes=axes,xyID=self.dispatch if axes=="xyz" else 0,zID=0,request=dict(m))
        try:
            if axes=="xyz":
                self.xy.move(self.dispatch,[x,y])
            self.current["zID"]=self.z.move(z)
        except BaseException as error:
            self.fault="Stage dispatch outcome unresolved: "+str(error)
            try:
                self.z.stop()
            except BaseException:
                pass
            raise ValueError(self.fault)

    def request(self, client, m):
        with self.lock:
            try:
                allowed={"v","op","session","reference","run","move","layer","attempt","axes","tick","xyTicks","zTicks","x","y","z"}
                if not isinstance(m,dict) or set(m)-allowed or integer(m,"v")!=1:
                    raise ValueError("Unsupported stage message")
                op=m["op"]
                if op=="hello":
                    return self.base()
                if op=="position":
                    return dict(**self.base(),x=self.a["position"][0],y=self.a["position"][1],z=self.b["position"],
                                xyMeasured=self.a["measured"],zMeasured=self.b["measured"],
                                valid=self.ready(),moving=not all(self.settled()),fault=self.fault,
                                manualAllowed=self.owner is None and self.ready() and all(self.settled()))
                if m["session"]!=self.session or m["reference"]!=self.reference:
                    raise ValueError("Stage session or coordinate reference changed")
                if op=="claim":
                    if self.owner is not None or not self.ready() or not all(self.settled()):
                        raise ValueError("Scan authority unavailable")
                    if not isinstance(m["run"],str) or not m["run"]:
                        raise ValueError("Run identity required")
                    self.owner,self.run=client,m["run"]
                    self.current=None
                    return self.base()
                if op=="jog":
                    if self.owner is not None:
                        raise ValueError("Manual movement unavailable during scan authority")
                    self._dispatch(dict(m,move=self.dispatch+1,layer=0,attempt=1))
                    return self.base()
                if self.owner!=client or m["run"]!=self.run:
                    raise ValueError("Scan authority required")
                if self.fault:
                    raise ValueError(self.fault)
                if op=="release":
                    if not self.ready() or not all(self.settled()):
                        raise ValueError("Standstill not established")
                    self.owner=None
                    return self.base()
                if op=="move":
                    if self.current and m==self.current["request"]:
                        return self.base()
                    if not integer(m,"move") or not integer(m,"attempt") or (self.current and m["move"]<=self.current["move"]):
                        raise ValueError("Stale move identity")
                    self._dispatch(m)
                    return self.base()
                if not self.current or any(m[k]!=self.current[k] for k in ("move","layer","attempt","axes")):
                    raise ValueError("Stale move result request")
                if op=="stop":
                    # No XY stop command: its existing move finishes.
                    if not self.settled()[1]:
                        self.current["zID"]=self.z.stop()
                    return self.base()
                if op!="check" or not self.ready():
                    raise ValueError("Stage confirmation unavailable")
                xy,z=self.settled()
                return dict(**self.base(),run=self.run,move=self.current["move"],layer=self.current["layer"],
                            attempt=self.current["attempt"],axes=self.current["axes"],xy=xy,z=z)
            except (ValueError,KeyError,TypeError) as error:
                return dict(v=1,ok=False,error=str(error))

    def disconnect(self, client):
        with self.lock:
            if self.owner==client:
                # The scan process could have died with a non-minimum AO value.
                # Even after stage standstill, do not grant manual authority.
                self.fault=self.fault or "Scan connection lost; DAQ output state requires operator review"
                self.owner=None
                try:
                    self.z.stop()
                except BaseException:
                    pass

    def close(self):
        self.z.close()
        deadline=time.monotonic()+31
        while self.xy.process.is_alive() and self.xy.poll()["moving"] and time.monotonic()<deadline:
            time.sleep(.01)
        self.xy.close()


def decode(line):
    def pairs(items):
        result={}
        for k,v in items:
            if k in result:
                raise ValueError("Duplicate JSON key")
            result[k]=v
        return result
    def invalid(value):
        raise ValueError("Nonfinite JSON constant")
    return json.loads(line,object_pairs_hook=pairs,parse_constant=invalid)


def serve(owner, port):
    stop=threading.Event()
    slots=threading.BoundedSemaphore(8)
    def poll():
        while not stop.wait(.01):
            owner.poll()
    poller=threading.Thread(target=poll,daemon=True)
    poller.start()
    def client(connection, identity):
        pending=b""; partial=None
        try:
            connection.settimeout(.5)
            while not stop.is_set():
                try:
                    chunk=connection.recv(512)
                except socket.timeout:
                    if partial is not None and time.monotonic()-partial>2:
                        break
                    continue
                if not chunk:
                    break
                if not pending:
                    partial=time.monotonic()
                pending+=chunk
                if len(pending)>4096:
                    break
                while b"\n" in pending:
                    line,pending=pending.split(b"\n",1)
                    try:
                        result=owner.request(identity,decode(line))
                    except (ValueError,UnicodeError) as error:
                        result=dict(v=1,ok=False,error=str(error))
                    connection.sendall((json.dumps(result,separators=(",",":"),allow_nan=False)+"\n").encode())
                if not pending:
                    partial=None
        finally:
            owner.disconnect(identity)
            connection.close()
            slots.release()
    try:
        with socket.socket() as listener:
            listener.bind(("127.0.0.1",port)); listener.listen(8); listener.settimeout(.5)
            print(f"{owner.mode} stage owner listening on 127.0.0.1:{port}",flush=True)
            while True:
                try:
                    connection,_=listener.accept()
                except socket.timeout:
                    continue
                if not slots.acquire(blocking=False):
                    connection.close(); continue
                threading.Thread(target=client,args=(connection,str(uuid.uuid4())),daemon=True).start()
    finally:
        stop.set()
        poller.join(timeout=2)
        owner.close()


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--port",type=int,default=48321)
    p.add_argument("--simulate",action="store_true")
    p.add_argument("--xy-config",type=Path)
    p.add_argument("--z-config",type=Path)
    a=p.parse_args()
    if a.simulate:
        xy=dict(simulate=True,settings=dict(SoftLimits_um=[[-1000,1000],[-1000,1000]]))
        z=ROOT/"movement"/"zfast"/"wpZWorker.simulator.json"
    else:
        if not a.xy_config or not a.z_config:
            p.error("Hardware requires explicit --xy-config and --z-config")
        xy=json.loads(a.xy_config.read_text(encoding="utf-8-sig")); z=a.z_config
    serve(StageOwner(xy,z),a.port)
