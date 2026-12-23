# WayPoint scan controller

The C++17 executables build on Windows and Unix. The scan command service supports the deterministic simulator, the bounded streaming sequencer with simulated adapters, and an explicit Windows hardware mode using NI-DAQmx and the independent hardware-stage service. Hardware-mode UI integration is implemented; physical commissioning described in [PLAN.md](PLAN.md) remains incomplete.

## Windows implementation and persistent control

From the WayPoint directory, using CMake on PATH or the CMake bundled with Visual Studio Build Tools:

```powershell
cmake -S native/scancontroller -B build/scancontroller -G "Visual Studio 17 2022" -A x64
cmake --build build/scancontroller --config Release --parallel 4
ctest --test-dir build/scancontroller -C Release --output-on-failure
```

Start these in separate terminals:

```powershell
./build/scancontroller/Release/StageController.exe
./build/scancontroller/Release/ScanController.exe --serve 48322 --stage-port 48321
```

In MATLAB, with WayPoint on the path:

```matlab
app = wpStartController(48322,48321);
```

This connects to existing processes and requires no ScanImage session. Slice saves a finalized geometry job under `output/controller-jobs`. Start, Pause, Resume and Cancel use callback-based TCP. Closing WayPoint closes the supervisor socket: a healthy active layer finishes, and the controller stays alive paused. Reopen WayPoint using `wpStartController` and explicitly Resume. Reconnect alone never moves a stage. Saved jobs are retained for the lifetime of a persistent run.

`WPScanControllerClient` can also control an existing file directly:

```matlab
client = WPScanControllerClient(48322);
% Once client.Connected is true:
client.startJob(fullfile(pwd,'native','scancontroller','representative.wpjob'));
% client.pause(); client.resume(); client.cancel();
```

The service keeps one supervising connection and up to seven observers. It uses version 1, bounded newline-delimited JSON on loopback. Every command includes the current session and a monotonically increasing sequence number; pause/resume/cancel also identify the run. Exact duplicate commands return a cached receipt. Reused IDs with different content, sequence gaps, stale sessions and stale runs are rejected. Polling snapshots keeps connections live; five seconds without a complete request closes a connection. Snapshots contain progress and the latest 64 numbered warnings, so consumers can detect an older warning gap. Up to 256 command receipts are retained; older sequence numbers are rejected rather than replayed.

Stage commands independently match session, coordinate reference, connection run, layer, attempt, move and requested axes. Position snapshots do not release exposure. XY finishes its active move on pause; only Z receives stop. Scan authority is released explicitly after the blank tail and standstill. A dropped scan connection during unresolved stage motion leaves jogs inhibited rather than claiming the stage stopped.

The persistent service prepares waveforms on a separate producer thread into a fixed pool (64 blocks of 4,096 frames, approximately 8 MiB). A generation change discards unpublished data from an interrupted attempt. The output/state thread performs no path file reads during playback. Windows locks the validated job against writes and replacement until the job ends. The deterministic standalone simulator remains available for fault injection. This is not yet a physical DAQ writer, nor a demonstration of a 4 GB cache under hardware load.

## Representative saved job

`export_saved_plan.py` reads whitelisted numeric geometry directly from MATLAB v7.3/HDF5. It never deserializes graphics, ScanImage objects or prepared waveform copies. It uses MATLAB's installed HDF5 DLL and Python's standard library:

```powershell
python native/scancontroller/export_saved_plan.py native/scancontroller/representative_plan_20261222_215251.mat native/scancontroller/representative.wpjob
./build/scancontroller/Release/wp_scan_sim.exe native/scancontroller/representative.wpjob --validate-only
```

The source and generated geometry remain local and ignored by Git. [representative.report.json](representative.report.json) records their identities, tile/Z order, settings and numeric calibrations captured in the source. The actual job has **6 tiles, 160 layers and 132,410 edges**, sampled at 100 kHz with 1 µm spacing. An offline run completed all 160 layers and 20,855,175 fake samples with no warnings or retries, using an 8,390,144-byte pool and at most eight committed frames. The export preserves geometry and categorical masks. It explicitly uses synthetic output units and zero beam lead; it is not a commissioned hardware job.

## Hardware modules and remaining integration

`daq.cpp` maintains separate accepted-write counts, requires matching attempt permission for exposure, checks minimum-power guards against a physical clock witness, and latches partial writes, task errors and lost clock references. `daq_writer.cpp` owns those calls on a dedicated thread with bounded command, block-reference and notice queues. It maintains short minimum-power holds, revokes late releases, reports controlled shortages, and stops the clock after verified minimum output. Its tests use an injected clock/backend.

`nidaq.cpp` implements direct NI-DAQmx task ownership: identity checks, beam/master and XY/slave tasks, receiver-before-master startup, no regeneration, preallocated channel conversion buffers, a real edge-count witness, and best-effort emergency minimum on uncertain output. The physical clock route, lag, minimum and crash behavior must be explicitly commissioned before `arm` can reserve tasks. Build the optional module with:

```powershell
cmake -S native/scancontroller -B build/scancontroller -DWP_ENABLE_NIDAQMX=ON
cmake --build build/scancontroller --config Release --parallel 4
./build/scancontroller/Release/ScanController.exe --daq-driver-check
```

The binding check loads installed function addresses only. It was run successfully on this PC; no task or output channel was created.

`hardware_stage.py` owns independent XY/Z adapters. Micro-Manager runs in an isolated Python process; Scientifica uses the existing checked PowerShell worker. The owner keeps both connections across authority changes, verifies correlated arrival, allows active XY to finish, stops Z independently and inhibits manual movement after unresolved scan ownership loss. Position telemetry retains separate conservative measurement times. It validates both target envelopes before dispatch. Test without devices using:

The C++ stage link accepts an explicit expected mode (`simulation`, `device-simulation`, or `hardware`), checks the owner reports fresh ready state, and correlates its move confirmations. The `stage_bridge` test exercises the C++ client against the independent Python owner with simulated XY/Z. Simulation startup requests only `simulation` mode. Hardware startup requests `hardware` mode and rejects a live coordinate reference that differs from its loaded configuration.

```powershell
python native/scancontroller/hardware_stage.py --simulate --port 48323
```

Physical startup requires explicit `--xy-config` and `--z-config` paths, with the previous workers/ScanImage having released their ports. It creates a fresh controller-coordinate reference; the hardware scan service requires that exact reference in its configuration and job frame. Tests exercise the adapter and owner with simulated devices, not the real COM ports.

**Remaining:** supply commissioned calibration and reference evidence and run the laser-disabled timing/fault tests. Hardware UI startup/export is implemented through `wpStartHardware`; physical validation remains incomplete. The physical clock route/witness, actual output lag, galvo slew/settling, minimum power and crash response are not established by software tests.

### Hardware configuration and UI handoff

`machine-session-xy.local.json` captures a valid user origin. Its XY zero offset is
(-878, 207) controller µm, so a displayed user (0, 0) must retain that offset.
Its Z sample-to-controller mapping differs from the earlier disconnected capture;
always interpret the selected file rather than copying an older transform.
Homing does not prove physical DAQ commissioning. The capture still records all
four physical commissioning assertions as false.
This newer capture specifies 250 kHz, controller Z = 12874.2 − sample Z µm,
and 0% beam power. Equal minimum and exposure commands are supported for a
zero-power job; normal reference, voltage-range and commissioning checks apply.

From the MATLAB command window, `timing = wpInspectControllerTiming()` prints
the capture's requested rate/period/beam lead and reads existing ScanImage DAQ
tasks' sample-clock rates, sources, timebases and trigger settings when available.
It creates no tasks and changes no output. Unavailable properties are retained
in `timing.Tasks(k).Unavailable`. Empty/no task readback is not clock evidence.
At the captured 250 kHz, one frame is 4 µs and 1.5 µs beam lead rounds to zero
frames. Configuration readbacks do not establish a wired clock route, measured
output lag, galvo settling, optical minimum or crash response. Use a clock
counter and simultaneous AO/feedback loopback capture or an oscilloscope to
measure those physical properties before setting commissioning flags.

Copy `commissioning.example.json` to a local evidence file and fill it from
measured results. Bind both the captured XY reference and the new hardware
owner's live reference, and verify the captured transforms still apply after
ownership changes. Do not use homing or a new owner UUID as evidence of that.
With the stage owner running, generate a new, immutable configuration directory:

```powershell
python native/scancontroller/prepare_hardware.py native/scancontroller/machine-session-xy.local.json commissioning.local.json output/hardware-session --controller build/scancontroller/Release/ScanController.exe
./build/scancontroller/Release/ScanController.exe --serve-hardware 48322 --stage-port 48323 --hardware-config output/hardware-session/service.json
```

The generator only reads a bounded live position reply, interprets numeric
calibration, and runs the production configuration validator without device
access. It rejects incomplete evidence and writes `commissioned.machine`,
`service.json`, `export.json` and the stage snapshot into a new directory.
The export manifest records SHA-256 identities for capture and evidence.

```matlab
app = wpStartHardware(fullfile(pwd,'output','hardware-session','export.json'));
```

The MATLAB client explicitly requires hardware mode for this startup and simulation
mode for simulation startup. The stage toolbar (or position label context menu)
opens absolute XYZ controls in controller microns. Manual moves require fresh
matching stage identity, owner-reported manual authority and an idle or paused
scan service. Requests are asynchronous and never automatically replayed.
Position values supplied to scene tools use the manifest's inverse stage
transform, preserving the captured user XY origin and sample Z convention.
Regenerate older export manifests to include `stageScale` and `stageOffset`.

Offline MATLAB UI and export checks (loopback fixtures only):

```matlab
addpath('tests'); testHardwareControllerUI; testHardwareJobExport;
```

Select the captured objective and scan settings, import/select a small object,
and Slice. Hardware exports retain sample/user coordinates in layer headers;
the machine profile converts those once into controller microns. Export rejects
changed objective, power or scan settings. Start and Resume require a fresh
position from the matching live hardware reference and a hardware scan service.
Restarting the owner requires regenerating configuration and slicing a new job.
Reconnect never starts or resumes motion. Pause/Resume/Cancel retain the existing
persistent service workflow.

Before a physical exposure test, complete the existing laser-disabled timing,
minimum-output and fault checks in PLAN.md. Offline integration tests exercise
the small two-layer fixture, configuration rejection, coordinate transforms and
export binding; they do not validate physical output or stage arrival.

The adapter-based sequencer in `sequencer.cpp` drives the stage interface and DAQ writer with a bounded threaded block producer. `ScanController --serve-integrated PORT` runs this path with simulated stage and DAQ backends. Tests cover multi-block playback, pause/resume, disconnect/reconnect, cancellation during recovery, stage faults, one successful shortage recovery and pausing after three failed retries. A shortage revokes exposure, waits for a physically qualified blank boundary, and restarts the entire interrupted layer with a new attempt and full XYZ positioning.

Hardware startup is explicit and requires a build with `WP_ENABLE_NIDAQMX=ON`:

```powershell
./build/scancontroller/Release/ScanController.exe --validate-hardware-config commissioned-service.json
./build/scancontroller/Release/ScanController.exe --serve-hardware 48322 --stage-port 48323 --hardware-config commissioned-service.json
```

The validation command parses files only; it does not load the driver, contact devices or establish that physical commissioning was performed. Hardware service startup copies the configuration and machine profile into memory. Each job is validated and retained under the existing file lease before connecting to the stage or arming output. Every initial connection and resume checks the live hardware stage reference before creating the NI writer. Hardware progress comes from the NI clock witness, without simulation pacing. Snapshots identify `mode: "hardware"`. Existing MATLAB simulation startup is unchanged; it does not prepare a commissioned hardware job.

The service configuration is a flat JSON object. All fields below are required; unknown fields are rejected. `machine` is a version-1 machine profile path relative to this JSON file. Its `frame`, the job's SETTINGS frame and `stageReference` must equal the live hardware owner's reference. The reference changes when that owner restarts, so a stale configuration cannot resume a run. Device identities and commissioning assertions must come from actual measurements; no executable profile for this microscope is supplied.

```json
{
  "v": 1,
  "machine": "commissioned.machine",
  "stageReference": "REPLACE_WITH_LIVE_COMMISSIONED_REFERENCE",
  "xySerial": "REPLACE", "beamSerial": "REPLACE",
  "xyModel": "REPLACE", "beamModel": "REPLACE",
  "witnessCounter": "REPLACE", "witnessTerminal": "REPLACE",
  "measuredOutputLagFrames": 0,
  "clockRouteVerified": false, "outputTimingVerified": false,
  "minimumVerified": false, "crashBehaviorVerified": false,
  "maximumWriteFrames": 1024, "bufferFrames": 8192,
  "clockTimeoutMilliseconds": 500,
  "rampFrames": 100, "queuedBlocks": 64
}
```

This illustrative configuration is intentionally rejected. Ramp duration, buffer sizes, lag and job blank guard must be commissioned for the selected sample rate and devices. The loader checks bounds, required evidence flags, identities and reference agreement; NI arm independently checks real board identities and commissioning requirements. The captured local machine session still has an invalid XY reference and false commissioning flags, so physical scanning remains unvalidated. Software tests use injected or simulated adapters and do not exercise real output channels.

While the original ScanImage/WayPoint session is still open, capture its numeric calibration and coordinate transforms with:

```matlab
wpCaptureControllerMachine(hWP)
```

The operator ran this successfully. `machine-session.local.json` records the numeric settings without acquiring output channels or commanding motion. `calibration_inputs.py` validates their interpretation into a separate local JSON report. The captured Z transform is **controller µm = 14510.88 − sample Z µm**, with 100 raw steps/µm. Both galvo scales are 0.011028936646922238 V per local µm; the captured beam command is 0 V minimum and 1.15 V at the job's 100% setting. The requested 1.5 µs lead quantizes to zero samples at 100 kHz. These are captured electrical commands, not optical measurements.

The capture's XY stage was **disconnected**: empty session/reference, invalid position, and default zero offset. That offset must not be promoted into a hardware job. The interpreter records this as a blocker, alongside all false physical commissioning flags. The capture is evidence, not an executable hardware profile.

CTest covers inputs, waveform equivalence, storage stalls, XY finish-on-pause, bounded preparation, JSON framing, ownership/replay, stale stage results, UI loss/reconnect, DAQ writer/ledger faults, independent stage adapters and coordinate interpretation. The MATLAB client integration test can be run separately:

```powershell
python native/scancontroller/matlab_client_test.py build/scancontroller/Release
```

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

The stage server listens on loopback port 48321. The scan process claims motion ownership on a persistent connection. It sends XYZ on initial positioning or a tile change and Z only within a tile. Versioned JSON correlates the simulated confirmations. Legacy display clients can send `POSITION\n` or `JOG x y z\n` when no scan client owns it and standstill is established. These are simulation commands in device units.

The fake clock advances stage motion through request/reply messages. The standalone `wp_scan_sim` command remains available for in-process tests.

## Run WayPoint with the simulation

Start `StageController` as above. In MATLAB, from the repository root:

```matlab
addpath(genpath('WayPoint'))
app = wpStartSimulated('/tmp/waypoint-scan-sim');
```

Import and select an object, then click **Slice**. WayPoint saves the finished path and beam mask to a temporary simulation job. **Start** launches `ScanController` with that job. **Pause** waits for the fake blank tail before stopping the simulated clock. **Resume** restores the full XYZ target and restarts the interrupted layer. **Cancel** ends the job, including while paused. The app polls XYZ on its own TCP connection to `StageController`, so position feedback remains available when no scan is running. Small jobs can complete quickly. Pass a slower fake clock rate as the third argument to `wpStartSimulated` to exercise the buttons.

This older demonstration uses a Java child-process pipe and does not support reconnecting after UI loss. Use `wpStartController` above for persistent TCP supervision on Windows or Unix. Both modes simulate hardware.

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

The repository’s [legacy text exporter](../../models/Stacks.m) supplies tile headers, stage positions, Z levels and XYZ rows with a travel flag. It may default that flag or omit Z. [Current scan preparation](../../scanning/wpPrepareScanPlan.m) supplies tile-relative paths, one explicit beam mask per edge, objective and scan settings. The new HDF5 export above uses those explicit fields from the representative saved job.

## Machine input and evidence

The built-in profile uses a synthetic coordinate frame. `--machine fixtures/synthetic.machine` exercises explicit source, device, channel, clock and calibration fields. Each of the profile's stage and galvo axis mappings is `scale offset minimum maximum` in the destination device's units. The simulator checks coordinate reference, sample rate, voltage ranges and all stage targets and galvo endpoints before any simulated move. It models a single calibrated exposure level and minimum level. Production calibration may require lookup tables or a different transform.

| Item | Available evidence | Still needed from microscope PC |
| --- | --- | --- |
| ScanImage profile | The supplied `MP2000_2023_RapidZ.m` maps motor axes as `[1 2 3]` with scales `[1 1 -1]`. ScanImage's X and Y motor resources are simulated, and its Z resource is `waypointz.Scientifica`. It agrees with the DAQ output assignments below. | `MaxHarkins.usr`, `MaxHarkins.cfg` and resolved runtime calibration. |
| X/Y galvo channels | The active MDF lists `Dev1/AO0` and `Dev1/AO1`, with feedback on `Dev2/AI10` and `Dev2/AI11`. The operator's live ScanImage X-galvo DAQ object identifies Dev1 as a non-simulated PCI-6110, serial `019298CD`. | Confirm physical assignments, galvo limits and usable feedback. |
| Pockels channel and clock | The active MDF lists `Dev2/AO1` and Dev2 as the auxiliary clock board. The operator's live ScanImage beam DAQ object identifies Dev2 as a non-simulated PCIe-6321, serial `0181B658`. Prior playback used `/Dev2/ao/SampleClock` as the Dev1 AO clock. | Confirm active channel, clock terminal and physical route. |
| Beam calibration | Historical profile lists 0–1.15 V, no beam feedback channel and an empty modulation LUT. `wpScanImageIO.m` takes beam lead and calibration from the live ScanImage objects. | Resolved minimum and exposure voltages or LUT, limits, lead and blanking guard. |
| XY stage | Local worker configuration specifies Prior XYStage on COM5, verified limits and controller-reported feedback, with no interruptible stop. User accepts finishing an active XY move. [VirtualStage contract](../../movement/VirtualStage-contract.md) defines controller µm as user position plus the captured zero offset. | Current session reference/offset and adapter integration behind the new owner. |
| Z stage | Supplied JSON specifies COM8, version 3.68, raw limits −890262 to 1619014, idle LIMITS byte CF and zero configured settling. Existing adapter converts 100 raw steps per µm; MDF applies a separate −1 Z sign. | Sample-to-controller session transform, independent ownership and measured settling. |
| Galvo calibration | `wpScanImageIO.m` takes the objective transform plus scanner LUTs and voltage limits from runtime objects. The historical MDF lists 0.5 V per optical degree for both mirrors. | Resolved mapping from tile-local µm to command voltages, allowable travel and slew, and measured settling. |

## What the simulator tests

- One continuously clocked two-layer stream, with a small FIFO. The next power command waits for the matching fake Z confirmation, the blank galvo ramp and settling, and prepared data. The tests exercise both arrival orders.
- Independent comparison to the midpoint grid and floor/ceil beam masking used by [the MATLAB sampler](../../scanning/wpSampleMaskedPath.m). Multiple playback block sizes exercise the same waveform, including short final blocks.
- Indexed playback of a generated multi-tile job with a 100,000-edge layer. The tests cap the frame pool and assert that output storage does not scale with file size.
- Simulated stalls interrupt an exposed layer, play a blank guard and restart from the beginning. Three automatic retries are permitted before pausing. Initial waits stay blank. A pause or cancel during recovery takes precedence over the retry.
- Profile and job rejection for missing fields, truncated files, ambiguous masks, coordinate frames and out-of-range commands.

The standalone simulator advances deterministically; the persistent service paces its fake clock and uses a real preparation thread. The ramp and stage delays remain synthetic. Explicit stall intervals exercise recovery in the deterministic simulator. Real storage throughput at the proposed multi-gigabyte budget, board transfers, optical blanking, galvo settling and failure behavior require commissioning.
