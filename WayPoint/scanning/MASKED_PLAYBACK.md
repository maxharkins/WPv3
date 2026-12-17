# Raster jump blanking

`wpExecuteScanPlan` sends each layer's entire path and `PathInfo.LaserOn`
mask to `wpScanImageIO`. Enable **Blank beam in large jumps** before slicing;
existing plans retain their original masks. Only inter-rectangle connectors
strictly longer than the configured threshold are marked dark.

The existing UI is wired through `WPStageController`: **Slice** calls
`wpPrepareScanPlan` and stores `app.hScanPlan`; **Start** calls
`startScanMapping`, validates that saved plan against the selected object and
settings, then calls `wpExecuteScanPlan` -> `wpScanImageIO` ->
`wpPlayMaskedPath`. No separate waveform import or playback command is needed.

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

XY and Z dispatch asynchronously together. Both arrivals are verified before
large plotting/buffer operations. `BeforeOutput` rechecks fresh XY/Z target
readback after upload, before either AO task starts. Finite output is not
interrupted solely because a MATLAB callback sees an old sample; cancellation,
known controller faults, unexpected motion and actual connection loss still
stop output. See `movement/zfast/README.md` for the Z interface.

Uploads use matching chunks (default 262144 samples) into full finite host
buffers, entirely before playback. This is not bounded-memory streaming;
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

One AO lease spans the scan. Consecutive layers with the same waveform ID
restart the existing finite tasks without recreating tasks or re-uploading
the buffer. A different waveform replaces the tasks and uploads its already
prepared voltages in chunks. All buffers end at calibrated beam OFF; cleanup
restores ScanImage AO ownership. NI task setup and the first upload still
happen at Start, not during Slice, so slicing does not reserve hardware or
change outputs. Per-layer plotting was removed from the exposure loop.

Build the native sampler with the existing `native/visitorder2d` CMake project,
target `wpMaskedWaveformNative`. Its binary goes in `scanning/private`.
The MATLAB reference sampler remains available for parity tests using
`UseNative=false`; normal Slice requires the native binary.
