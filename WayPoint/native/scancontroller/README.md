# WayPoint scan controller simulator

This C++17 executable runs on the Mac with a fake sample clock, stage and DAQ FIFO. Each clock tick emits one synchronized X, Y and Pockels frame. The executable has no hardware, ScanImage or MATLAB dependencies.

## Build and run

```sh
cmake -S WayPoint/native/scancontroller -B /tmp/waypoint-scan-sim -DCMAKE_BUILD_TYPE=Release
cmake --build /tmp/waypoint-scan-sim
ctest --test-dir /tmp/waypoint-scan-sim --output-on-failure
/tmp/waypoint-scan-sim/wp_scan_sim WayPoint/native/scancontroller/fixtures/two_layers.wpjob \
    --fifo 3 --block 4 --pool 3 --z-ticks 25 --trace
```

The trace shows every accepted and clocked frame with an absolute sample index, layer, attempt, and output values. A frame is the smallest write in this fake FIFO. The read-ahead pool prepares frames in larger, reusable blocks, which can span the rest of the current layer and future layers. Use `--help` for injected storage stalls, pause, cancel and the optional machine profile. Use `--validate-only` to parse and index without simulating output.

## Run as two processes on macOS

Run these in separate terminals after building.

```sh
/tmp/waypoint-scan-sim/StageController
/tmp/waypoint-scan-sim/ScanController WayPoint/native/scancontroller/fixtures/two_layers.wpjob --trace
```

The stage server listens on loopback port 48321. The scan process claims motion ownership on a persistent connection. It sends XYZ on initial positioning or a tile change and Z only within a tile. Move IDs correlate the simulated confirmations. An independent client can send `POSITION\n` to read the stage directly or `JOG x y z\n` when no scan client owns it. Closing the scan connection releases ownership. These are simulation commands in device units.

The fake clock advances stage motion through request/reply messages. The standalone `wp_scan_sim` command remains available for in-process tests.

## Run WayPoint with the simulation

Start `StageController` as above. In MATLAB, from the repository root:

```matlab
addpath(genpath('WayPoint'))
app = wpStartSimulated('/tmp/waypoint-scan-sim');
```

Import and select an object, then click **Slice**. WayPoint saves the finished path and beam mask to a temporary simulation job. **Start** launches `ScanController` with that job. **Pause** waits for the fake blank tail before stopping the simulated clock. **Resume** restores the full XYZ target and restarts the interrupted layer. **Cancel** ends the job, including while paused. The app polls XYZ on its own TCP connection to `StageController`, so position feedback remains available when no scan is running. Small jobs can complete quickly. Pass a slower fake clock rate as the third argument to `wpStartSimulated` to exercise the buttons.

In this mode, a Java child-process pipe carries scan commands and status, and a separate loopback TCP connection carries stage positions. It requires no ScanImage session. Native Windows and hardware adapters are separate from this demonstration.

With a fresh stage process running on the stated port, the MATLAB integration test is:

```matlab
addpath('WayPoint/tests')
testSimulatedScanUI('/tmp/waypoint-scan-sim',48321)
```

## Job input

The checked-in two-layer fixture is synthetic. It represents the outputs of the current WayPoint planner and includes a travel segment shorter than one sample. Its text format is an adapter input for the simulator. The existing planner and its save path are unchanged.

```text
WP_SCAN_JOB 1
SETTINGS simulation 250000 0.4 2 3
LAYER 1 1 10 20 30 0 0
EDGE 1 0 1
EDGE 1.1 0 0
END_LAYER
END_JOB
```

- `SETTINGS` defines the coordinate reference, samples per second per channel, path sample spacing in µm, beam lead in samples and blank guard in samples.
- `LAYER` defines tile and layer IDs, the stage target XYZ in µm in the named coordinate frame, and the tile-local start XY in µm. IDs increase in playback order. Within a tile, stage XY remains fixed.
- `EDGE` defines the tile-local destination XY and an explicit exposure bit for the edge from the previous point. A value of 0 commands calibrated minimum power. Zero-length edges do not consume output samples.

The reader validates the completed file in one pass and writes a temporary disk index with byte offsets, endpoints, lengths and sample counts. The simulator can seek to any indexed layer, including on retry. The reader holds one edge at a time. The waveform generator keeps the global sample grid and beam lead across block boundaries. The file must remain unchanged while open. Parsing the full file and writing the index have startup costs proportional to the input.

The repository’s [legacy text exporter](../../models/Stacks.m) supplies tile headers, stage positions, Z levels and XYZ rows with a travel flag. It may default that flag or omit Z. [Current scan preparation](../../scanning/wpPrepareScanPlan.m) supplies tile-relative paths, one explicit beam mask per edge, objective and scan settings. The simulator intentionally requires unambiguous masks and coordinates. A representative saved job from the microscope PC is still needed before selecting or implementing the production file adapter.

## Machine input and evidence

The built-in profile uses a synthetic coordinate frame. `--machine fixtures/synthetic.machine` exercises explicit source, device, channel, clock and calibration fields. Each of the profile's stage and galvo axis mappings is `scale offset minimum maximum` in the destination device's units. The simulator checks coordinate reference, sample rate, voltage ranges and all stage targets and galvo endpoints before any simulated move. It models a single calibrated exposure level and minimum level. Production calibration may require lookup tables or a different transform.

| Item | Available evidence | Still needed from microscope PC |
| --- | --- | --- |
| ScanImage profile | The supplied `MP2000_2023_RapidZ.m` maps motor axes as `[1 2 3]` with scales `[1 1 -1]`. ScanImage's X and Y motor resources are simulated, and its Z resource is `waypointz.Scientifica`. It agrees with the DAQ output assignments below. | `MaxHarkins.usr`, `MaxHarkins.cfg` and resolved runtime calibration. |
| X/Y galvo channels | Historical profile lists `Dev1/AO0` and `Dev1/AO1`, with feedback on `Dev2/AI10` and `Dev2/AI11`. Prior [playback notes](../../scanning/MASKED_PLAYBACK.md) mention a PCI-6110. | Actual board models, serial identities, assignments, galvo limits and usable feedback. |
| Pockels channel and clock | Historical profile lists `Dev2/AO1` and Dev2 as the auxiliary clock board. Prior playback used `/Dev2/ao/SampleClock` as the Dev1 AO clock. | Active channel, clock terminal and physical route. |
| Beam calibration | Historical profile lists 0–1.15 V, no beam feedback channel and an empty modulation LUT. `wpScanImageIO.m` takes beam lead and calibration from the live ScanImage objects. | Resolved minimum and exposure voltages or LUT, limits, lead and blanking guard. |
| XY stage | [VirtualStage contract](../../movement/VirtualStage-contract.md) defines controller µm as user position plus the captured zero offset. | Device and adapter identity, readback semantics, travel limits and current coordinate reference. |
| Z stage | [Z worker notes](../../movement/zfast/README.md) specify commissioned COM8 and ScanImage's mapped sample frame. The RapidZ MDF leaves the Scientifica Z section empty. The COM7 and COM4 entries belong to PMT controllers. | The file referenced by `WAYPOINT_Z_CONFIG`, controller identity, raw steps per µm, offset, limits and settling policy. |
| Galvo calibration | `wpScanImageIO.m` takes the objective transform plus scanner LUTs and voltage limits from runtime objects. The historical MDF lists 0.5 V per optical degree for both mirrors. | Resolved mapping from tile-local µm to command voltages, allowable travel and slew, and measured settling. |

## What the simulator tests

- One continuously clocked two-layer stream, with a small FIFO. The next power command waits for the matching fake Z confirmation, the blank galvo ramp and settling, and prepared data. The tests exercise both arrival orders.
- Independent comparison to the midpoint grid and floor/ceil beam masking used by [the MATLAB sampler](../../scanning/wpSampleMaskedPath.m). Multiple playback block sizes exercise the same waveform, including short final blocks.
- Indexed playback of a generated multi-tile job with a 100,000-edge layer. The tests cap the frame pool and assert that output storage does not scale with file size.
- Simulated stalls interrupt an exposed layer, play a blank guard and restart from the beginning. Three automatic retries are permitted before pausing. Initial waits stay blank. A pause or cancel during recovery takes precedence over the retry.
- Profile and job rejection for missing fields, truncated files, ambiguous masks, coordinate frames and out-of-range commands.

The simulator advances deterministically without wall-clock waits. The ramp uses a configurable fake travel time, and the fake stage reports a configured arrival delay. The program models input unavailability through explicit stall intervals. Real storage throughput, thread scheduling, board transfers, optical blanking, galvo settling and failure behavior require later commissioning. The pause test checks the last clocked blank and resume layer. Reconnection and stage ownership across processes are outside this executable.
