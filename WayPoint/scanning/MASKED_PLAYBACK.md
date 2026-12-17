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

Uploads use matching chunks (default 262144 samples) into full finite host
buffers, entirely before playback. This is not bounded-memory streaming;
the complete layer must fit in memory. Buffer chunks do not restart tasks or
change beam state. Cleanup stops tasks, restores AO ownership and blanks the
beam on completion, cancellation or errors.

For a hardware-free calibrated preview, call `wpPlayMaskedPath` with
`PrepareOnly=true`; returned stats contain `XY_V`, `Beam_V`, and `LaserOn`.
This mode creates no NI task, releases no resources and changes no outputs.
Before exposure, verify physical clock routing and alignment with the beam
disabled. Hardware-free tests: `testMaskedPathSampling`,
`testMaskedPlayback`, and `testStageIntegration`.
