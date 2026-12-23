"""Configuration rejection and offline validation; never contacts hardware."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

exe = Path(sys.argv[1])
fixture = Path(__file__).parent / "fixtures" / "synthetic.machine"
with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    machine = root / "test.machine"
    machine.write_text(fixture.read_text().replace("frame=simulation", "frame=test-controller-reference"))
    config = dict(v=1, machine="test.machine", stageReference="test-controller-reference",
                  xySerial="001", beamSerial="002", xyModel="test-xy", beamModel="test-beam",
                  witnessCounter="test/ctr0", witnessTerminal="/test/PFI0",
                  measuredOutputLagFrames=0, clockRouteVerified=True, outputTimingVerified=True,
                  minimumVerified=True, crashBehaviorVerified=True, maximumWriteFrames=256,
                  bufferFrames=1024, clockTimeoutMilliseconds=500, rampFrames=100, queuedBlocks=8)
    path = root / "test.json"
    def validate(value, expected):
        path.write_text(json.dumps(value))
        result = subprocess.run([str(exe), "--validate-hardware-config", str(path)], capture_output=True, text=True, timeout=5)
        assert (result.returncode == 0) == expected, (result.stdout, result.stderr)
    validate(config, True)
    for key, value in [("minimumVerified", False), ("clockRouteVerified", False),
                       ("outputTimingVerified", False), ("crashBehaviorVerified", False),
                       ("stageReference", "stale-reference"), ("queuedBlocks", 0),
                       ("maximumWriteFrames", 0), ("bufferFrames", 1),
                       ("clockTimeoutMilliseconds", 2**32 + 500), ("witnessTerminal", ""),
                       ("measuredOutputLagFrames", 256), ("unexpected", True)]:
        validate(dict(config, **{key: value}), False)
    for key in config:
        value = dict(config)
        del value[key]
        validate(value, False)
    result = subprocess.run([str(exe), "--serve-hardware", "48322"], capture_output=True, timeout=5)
    assert result.returncode != 0
print("Hardware configuration validation passed without device access")
