"""Exercise isolated adapter plumbing against simulated XY and the real Z worker in simulator mode."""
from pathlib import Path
import time
from stage_devices import ROOT, XYDevice, ZDevice
from hardware_stage import StageOwner


def run():
    xy = XYDevice(dict(simulate=True, simulation_speed_um_s=10000,
                       settings=dict(SoftLimits_um=[[-1000,1000],[-1000,1000]])))
    z = ZDevice(ROOT / "movement" / "zfast" / "wpZWorker.simulator.json")
    try:
        def wait(predicate, timeout=10):
            end=time.monotonic()+timeout
            while time.monotonic()<end:
                a,b=xy.poll(),z.poll()
                assert not a["fault"],a
                assert not b["fault"],b
                if predicate(a,b):
                    return a,b
                time.sleep(.01)
            raise AssertionError((a,b))
        wait(lambda a,b:a["ready"] and b["ready"])
        xy.move(17,[10,20]); z_id=z.move(5)
        a,b=wait(lambda a,b:xy.completed==17 and z.completed==z_id)
        assert a["position"]==[10,20] and abs(b["position"]-5)<.1
        assert time.monotonic()-a["measured"]<.5 and time.monotonic()-b["measured"]<.5
        # Z-only progression dispatches no further XY operation.
        z_id=z.move(0)
        wait(lambda a,b:z.completed==z_id)
        assert xy.completed==17
        print("Independent XY/Z adapter processes, correlated arrival, Z-only move and measurement timestamps passed")
    finally:
        xy.close(); z.close()
    owner=StageOwner(dict(simulate=True,simulation_speed_um_s=10000,
                         settings=dict(SoftLimits_um=[[-1000,1000],[-1000,1000]])),
                     ROOT/"movement"/"zfast"/"wpZWorker.simulator.json")
    try:
        deadline=time.monotonic()+10
        while not owner.ready() and time.monotonic()<deadline:
            owner.poll(); time.sleep(.01)
        identity=dict(v=1,session=owner.session,reference=owner.reference,run="test")
        assert owner.request('manual',dict(v=1,op='position'))['manualAllowed']
        assert owner.request("scan",dict(identity,op="claim"))["ok"]
        assert not owner.request('manual',dict(v=1,op='position'))['manualAllowed']
        invalid=dict(identity,op="move",move=1,layer=0,attempt=1,axes="xyz",x=10,y=20,z=999)
        assert not owner.request("scan",invalid)["ok"]
        assert owner.dispatch==0 and owner.current is None,"Known invalid Z dispatched XY first"
        move=dict(identity,op="move",move=1,layer=0,attempt=1,axes="xyz",x=10,y=20,z=5)
        assert owner.request("scan",move)["ok"]
        assert not owner.request("manual",dict(identity,op="jog",axes="xyz",x=0,y=0,z=0))["ok"]
        deadline=time.monotonic()+3
        while not all(owner.settled()) and time.monotonic()<deadline:
            owner.poll(); time.sleep(.01)
        result=owner.request("scan",dict(identity,op="check",move=1,layer=0,attempt=1,axes="xyz"))
        assert result["ok"] and result["xy"] and result["z"],result
        assert owner.request("scan",dict(identity,op="release"))["ok"]
        owner.disconnect("scan")
        assert not owner.fault,"Released connection faulted the stage"
        assert owner.request('manual',dict(v=1,op='position'))['manualAllowed']
        assert owner.request('manual',dict(identity,op='jog',axes='xyz',x=0,y=0,z=0))['ok']
        assert not owner.request('manual',dict(v=1,op='position'))['manualAllowed']
        deadline=time.monotonic()+3
        while not all(owner.settled()) and time.monotonic()<deadline:
            owner.poll(); time.sleep(.01)
        assert all(owner.settled())
        assert owner.request("other",dict(identity,op="claim"))["ok"]
        owner.disconnect("other")
        assert owner.fault,"Unresolved scan ownership loss was silently released"
        assert not owner.request('manual',dict(v=1,op='position'))['manualAllowed']
        print("Standalone stage owner: matching confirmations, manual authority and abandoned-owner fault passed")
    finally:
        owner.close()


if __name__=="__main__":
    run()
