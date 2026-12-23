"""Process-level contract checks; these executables use simulated devices only."""
import argparse
import json
import socket
import subprocess
import tempfile
import time
from pathlib import Path


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


class Client:
    def __init__(self, port):
        self.socket = socket.create_connection(("127.0.0.1", port), timeout=2)
        self.file = self.socket.makefile("rwb", buffering=0)

    def request(self, value):
        self.file.write((json.dumps(value, separators=(",", ":")) + "\n").encode())
        result = json.loads(self.file.readline(65536))
        assert result["v"] == 1, result
        return result

    def close(self):
        self.file.close()
        self.socket.close()


def wait_for(client, predicate, timeout=8):
    end = time.monotonic() + timeout
    while time.monotonic() < end:
        state = client.request(dict(v=1, op="snapshot"))
        assert state["ok"], state
        assert state["state"] != "Faulted", state
        if predicate(state):
            return state
        time.sleep(.01)
    raise AssertionError(f"Timed out: {state}")


def run(build, integrated=False):
    suffix = ".exe" if (build / "ScanController.exe").exists() else ""
    stage_port, scan_port = free_port(), free_port()
    processes, clients = [], []
    try:
        for name, args, port in (
            ("StageController", [str(stage_port)], stage_port),
            ("ScanController", ["--serve-integrated" if integrated else "--serve", str(scan_port), "--stage-port", str(stage_port), "--clock-hz", "1000"], scan_port),
        ):
            process = subprocess.Popen([str(build / (name + suffix)), *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            processes.append(process)
            assert b"SIMULATION" in process.stdout.readline(), name
        client = Client(scan_port)
        clients.append(client)
        state = client.request(dict(v=1, op="attach"))
        assert state["ok"] and state["state"] == "Idle", state
        assert not client.request(dict(v=2, op="attach"))["ok"]
        assert not client.request(dict(v=1, op="attach", unknown=True))["ok"]
        session = state["session"]
        seq = 0

        def command(op, **kw):
            nonlocal seq
            seq += 1
            value = dict(v=1, op=op, session=session, seq=seq, **kw)
            result = client.request(value)
            assert result["ok"], result
            return value, result

        with tempfile.TemporaryDirectory(prefix="wp_service_") as temporary:
            path = Path(temporary) / "job with spaces µm.wpjob"
            path.write_text("WP_SCAN_JOB 1\nSETTINGS simulation 250000 .4 2 3\n"
                            "LAYER 1 1 10 20 30 0 0\nEDGE 800 0 1\nEND_LAYER\n"
                            "LAYER 1 2 10 20 31 0 0\nEDGE 800 0 1\nEND_LAYER\nEND_JOB\n")
            start, accepted = command("start", job=str(path))
            run_id = accepted["run"]
            assert client.request(start) == accepted, "Duplicate Start was not idempotent"
            changed = {**start, "job": "different"}
            assert not client.request(changed)["ok"], "Reused command was accepted"
            assert not client.request(dict(v=1, op="cancel", session="old", seq=seq+1, run=run_id))["ok"]
            observer = Client(scan_port)
            clients.append(observer)
            assert not observer.request(dict(v=1, op="attach"))["ok"]
            assert not observer.request(dict(v=1, op="cancel", session=session, seq=seq+1, run=run_id))["ok"]
            wait_for(client, lambda s: s["state"] == "Running")
            client.close()
            clients.remove(client)
            paused = wait_for(observer, lambda s: s["state"] == "Paused")
            assert paused["completed"] == 1 and paused["layer"] == 1 and paused["supervisionLost"], paused
            assert processes[1].poll() is None, "Controller exited after UI loss"
            client = observer
            attached = client.request(dict(v=1, op="attach"))
            assert attached["state"] == "Paused", "Reconnect resumed automatically"
            time.sleep(.05)
            assert client.request(dict(v=1, op="snapshot"))["state"] == "Paused"
            with socket.create_connection(("127.0.0.1", stage_port), timeout=2) as stage:
                stage.sendall(b"JOG 1 2 3\n")
                assert stage.recv(512) == b"OK\n", "Manual authority was not released"
            command("resume", run=run_id)
            wait_for(client, lambda s: s["state"] == "Running")
            with socket.create_connection(("127.0.0.1", stage_port), timeout=2) as stage:
                stage.sendall(b"POSITION\n")
                assert stage.recv(512).decode().startswith("POSITION 10 20 31 0"), "Resume did not restore XYZ"
            command("pause", run=run_id)
            paused = wait_for(client, lambda s: s["state"] == "Paused")
            assert paused["completed"] == 1 and paused["layer"] == 1, paused
            command("cancel", run=run_id)
            wait_for(client, lambda s: s["state"] == "Cancelled")
            command("start", job=str(path))
            wait_for(client, lambda s: s["state"] == "Running")
            command("cancel", run=run_id+1)
            wait_for(client, lambda s: s["state"] == "Cancelled")
            # Incomplete files are rejected by the worker before any move.
            bad = Path(temporary) / "incomplete.wpjob"
            bad.write_text("WP_SCAN_JOB 1\n")
            command("start", job=str(bad))
            end = time.monotonic() + 2
            while time.monotonic() < end:
                fault = client.request(dict(v=1, op="snapshot"))
                if fault["state"] == "Faulted":
                    break
                time.sleep(.01)
            assert fault["state"] == "Faulted" and fault["error"], fault
        stage = Client(stage_port)
        clients.append(stage)
        hello = stage.request(dict(v=1, op="hello"))
        identity = dict(v=1, session=hello["session"], reference=hello["reference"], run="correlation-test")
        assert stage.request(dict(**identity, op="claim"))["ok"]
        move = dict(**identity, move=1, layer=4, attempt=2, axes="xyz")
        accepted_move = dict(**move, op="move", tick=0, xyTicks=100, zTicks=50, x=17.5, y=-2.0, z=8.0)
        assert stage.request(accepted_move)["ok"]
        assert stage.request(accepted_move)["ok"], "Exact move replay failed"
        assert not stage.request({**accepted_move, "x": 19})["ok"], "Move ID permitted a different target"
        first = stage.request(dict(**move, op="check", tick=1))
        assert not first["xy"] and not first["z"]
        assert stage.request(dict(**move, op="stop"))["ok"]
        stopping = stage.request(dict(**move, op="check", tick=2))
        assert not stopping["xy"] and stopping["z"], "Z stop falsely stopped XY"
        assert not stage.request(dict(**identity, op="release"))["ok"], "Manual authority released before standstill"
        assert not stage.request({**move, "op": "check", "tick": 100, "reference": "old"})["ok"]
        assert not stage.request({**move, "op": "check", "tick": 100, "attempt": 1})["ok"]
        settled = stage.request(dict(**move, op="check", tick=100))
        assert settled["xy"] and settled["z"] and settled["move"] == 1 and settled["attempt"] == 2
        assert stage.request(dict(**identity, op="release"))["ok"]
        position = stage.request(dict(v=1, op="position"))
        assert position["x"] == 17.5 and position["y"] == -2 and position["valid"]
        print("Windows/process control: replay, ownership, UI loss, reconnect, XYZ resume, pause, cancel and validation passed")
    finally:
        for client in clients:
            client.close()
        for process in reversed(processes):
            process.terminate()
            process.wait(timeout=5)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("build", type=Path)
    parser.add_argument("--integrated", action="store_true")
    arguments=parser.parse_args()
    run(arguments.build.resolve(), arguments.integrated)
