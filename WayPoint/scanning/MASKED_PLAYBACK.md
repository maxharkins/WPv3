# Raster jump blanking

`wpExecuteScanPlan` sends each layer's entire path and `PathInfo.LaserOn`
mask to `wpScanImageIO`. Enable **Blank beam in large jumps** before slicing;
existing plans retain their original masks. Only inter-rectangle connectors
strictly longer than the configured threshold are marked dark.

The existing UI is wired through `WPStageController`: **Slice** calls
`wpPrepareScanPlan` and stores `app.hScanPlan`; **Start** calls
`startScanMapping`, validates that saved plan against the selected object and
settings, then calls `wpExecuteScanPlan` and `wpScanImageIO`. Playback uses
verified per-layer execution by default, or `wpExecuteHybridScanPlan` and
`WPScanStream` when streaming is enabled. `wpPlayMaskedPath` prepares voltage
buffers and supports per-layer playback.
No separate waveform import or playback command is needed.

`wpSampleMaskedPath` generates one midpoint sample grid for XY and the beam.
The mask remains binary. Sample intervals touching a dark connector are
blanked, including connectors shorter than one sample. Zero-length edges are
removed together with their mask entries. There is no corner smoothing or
additional sharp-turn blanking.

`wpPlayMaskedPath` converts XY through the objective calibration and scanner
voltage mapping, and power through the beam's `convertPowerFraction2Volt`.
Beam-off voltage is calibrated, not assumed to be zero. The positive beam
lead from `hSI.hScan2D.beamClockDelay` advances the command by the nearest
whole output sample, matching ScanImage's shift convention. Returned stats
include both requested and effective lead. Initial/final beam-off holds
include 2 ms settling time.

For the Dev1 galvos / Dev2 beam arrangement, Dev2 AO produces the sample
clock and Dev1 AO consumes `/Dev2/ao/SampleClock`. Both tasks are committed
before either starts, and Dev1 is armed before Dev2 starts. This follows
ScanImage's auxiliary-board-master arrangement, but uses the beam AO clock
rather than borrowing or changing ScanImage's acquisition counter task.
DAQmx automatically resolves the cross-device route using the installed NI
configuration. A routable, physically connected timing bus is still required:
successful task configuration alone cannot prove a cable is connected.
There is no software-timed beam fallback. Coerced output rates are rejected
so the sampling speed and lead compensation cannot silently change.

In fully verified per-layer mode, XY and Z dispatch asynchronously together.
Both arrivals are verified before
large plotting/buffer operations. `BeforeOutput` rechecks fresh XY/Z target
readback after upload, before either AO task starts. Finite output is not
interrupted solely because a MATLAB callback sees an old sample; cancellation,
known controller faults, unexpected motion and actual connection loss still
stop output. See `movement/zfast/README.md` for the Z interface.

The legacy per-layer playback API uploads matching chunks (default 262144
samples) into full finite host
buffers, entirely before playback. That API is not bounded-memory streaming;
the complete layer must fit in memory. Buffer chunks do not restart tasks or
change beam state. Cleanup stops tasks, restores AO ownership and blanks the
beam on completion, cancellation or errors.

For separate devices, the beam/master buffer includes one final calibrated
OFF sample beyond the N XY samples. The PCI-6110's externally clocked AO
engine needs that N+1 clock edge to report finite completion. This does not
add an exposed sample or repeat the XY path. Stats distinguish `N_total`
(XY samples) from `N_beam` (clock-producing beam samples); prepared `Beam_V`
and its `LaserOn` mask include this final OFF sample. Same-device playback
does not need the extra sample. Interrupted tasks use ScanImage's `abort()`;
normal completion uses `stop()`. A timeout records per-task generated counts
before cleanup so a missing clock can be distinguished from a completion
edge issue. Timeout alone does not establish that no exposure was delivered.

For a hardware-free calibrated preview, call `wpPlayMaskedPath` with
`PrepareOnly=true`; returned stats contain `XY_V`, `Beam_V`, and `LaserOn`.
This mode creates no NI task, releases no resources and changes no outputs.
Before exposure, verify physical clock routing and alignment with the beam
disabled. Hardware-free tests: `testMaskedPathSampling`,
`testMaskedPlayback`, and `testStageIntegration`.


Slice now prepares playback as well as geometry. `wpMaskedWaveformNative`
(C++17 MEX) samples each distinct polyline and its categorical edge mask;
ScanImage converts those samples to calibrated galvo/beam voltages during
Slice. Identical paths/masks share one waveform entry across Z layers.
Start validates the settings, calibration snapshot, hardware channels and
beam timing, then uses those buffers without resampling or recalibration.
Changing these inputs requires Slice again.

One AO lease spans the scan. The optional **Stream small Z steps asynchronously**
mode groups consecutive layers in each tile when their planned Z difference is
no greater than the object's Z spacing plus max(0.1 um, 5% of spacing).
Mesh spacing is the physical slice Z resolution; template spacing is the
configured scan Z spacing. The
hardware sample clock runs across those layer buffers without restarting tasks.
A bounded host buffer is refilled while output is running; regeneration is
disabled so an old layer cannot repeat when the producer falls behind. Different
waveform IDs share the same retained tasks and channels.

Each group uses continuous, non-regenerating output. Only the current layer and
calibrated beam-OFF samples enter the queue. The dark samples hold the last XY
position. Both devices receive equal sample counts; a dark clock edge after each
layer allows the externally clocked XY device to latch its last sample. After the
final layer, only dark samples remain queued while MATLAB stops the tasks.
Task objects are retained across groups and tiles and cleared at scan termination.

The first layer of each tile, larger Z gaps, and resumed output are positioned
with the beam OFF. XY waits for its specific worker command's Verified result,
without repeating a settling wait after that result. Z also finishes before the
boundary starts output. Subsequent Z commands are dispatched only after the
preceding layer finishes, while dark samples are playing. The next waveform is
queued only after the dispatch call returns. This does not wait for physical Z
arrival; movement can continue during the next layer. `DarkReserve_s` initially
provides 250 ms of protection during the blocking dispatch call. The reserve
then targets measured dispatch consumption plus 25% and 10 ms, with a 20 ms
floor (`DarkReserveFloor_s`). It grows immediately and shrinks at most 15% per
transition, within buffer capacity. The learned reserve survives groups and
resume within the scan. Diagnostics include the next reserve. Any unconsumed dark samples must
play before the next waveform, so the transition includes that residual. If the
reserve is exhausted, output fails without queuing the next layer. Diagnostics
record dispatch duration, actual queued dark samples, and hardware layer offsets.

XY feedback and cached Z readback/age are sampled during output into
`run.Feedback`; the Z worker also publishes position telemetry during travel.
These reads do not become arrival/freshness gates for small layer transitions.
Communication faults, changed coordinate references, cancellation and DAQ
underflow remain terminal. No automatic motion replay occurs on reconnect.

Pause stops output, restores calibrated OFF and retains task objects. Resume
positions the current layer with the beam OFF, then continues from its generated
sample offset, excluding inserted dark samples, rather than replaying a whole exposed layer. A short calibrated
OFF hold precedes the remaining samples to reposition the galvos.

Leave the streaming option disabled for fully verified, per-layer execution
path. It also retains task objects when switching waveform IDs, reconfiguring
and uploading the finite buffer while beam OFF. Native imaging mosaics always wait for their XY tile transfer before their
ScanImage GRAB; this ablation option does not remove that gate.

Hardware-free regressions: `testScanStreaming`, `testHybridScanPlan`,
`testMaskedPlayback`, `testAsyncZController`, and `testStageIntegration`.

Build the native sampler with the existing `native/visitorder2d` CMake project,
target `wpMaskedWaveformNative`. Its binary goes in `scanning/private`.
The MATLAB reference sampler remains available for parity tests using
`UseNative=false`; normal Slice requires the native binary.
