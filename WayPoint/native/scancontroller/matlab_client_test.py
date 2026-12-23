"""Run the MATLAB client contract against freshly launched simulation processes."""
import argparse
from pathlib import Path
import subprocess
from service_tests import free_port


def run(build, matlab):
    stage_port, scan_port = free_port(), free_port()
    processes = []
    try:
        for name, args in (("StageController.exe", [str(stage_port)]),
                           ("ScanController.exe", ["--serve", str(scan_port), "--stage-port", str(stage_port)])):
            p = subprocess.Popen([str(build/name), *args], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            processes.append(p)
            assert b"SIMULATION" in p.stdout.readline()
        tests = str(Path(__file__).resolve().parents[2] / "tests").replace("'", "''")
        result = subprocess.run([str(matlab), "-batch", f"addpath('{tests}'); testScanControllerClient({scan_port});"], timeout=180)
        if result.returncode:
            raise SystemExit(result.returncode)
    finally:
        for p in reversed(processes):
            p.terminate()
            p.wait(timeout=5)


if __name__ == "__main__":
    p = argparse.ArgumentParser()
    p.add_argument("build", type=Path)
    p.add_argument("--matlab", type=Path, default=Path(r"C:\Program Files\MATLAB\R2024a\bin\matlab.exe"))
    a = p.parse_args()
    run(a.build.resolve(), a.matlab.resolve())
