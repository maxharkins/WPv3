> Reference protocol imported from main. See README.md in this directory for
> what is available on this branch; the hardware acquisition workflow is not ported.

# Stage and image calibration

## Current acquisition workflow

Calibration now builds and saves `result.waypoints` before acquisition. A single
native slow-stack GRAB acquires one frame per waypoint (147 slices by default).
The stage moves to the first waypoint before starting. Each `sliceDone` callback
records telemetry/time and moves and settles at the next XY waypoint before
returning control to ScanImage. ScanImage then waits its inter-slice delay and
triggers the next slice. `SliceInterval_s` (default 2 seconds) is this additional
delay, not a fixed start-to-start period. It is at least `LateDelay_s`.
Repeated center slices do not issue another stage movement.

ROI selection, feature tracking and fitting happen only after the full GRAB.
Raw frames survive a processing failure; acquisition telemetry is saved before
processing. Stack settings and listeners are restored/removed on exit.

The stack uses zero Z step, one volume and shutter closure between slices.
ScanImage still manages its native Z actuator. This supersedes the older
fixed-focus/no-stack/no-Z claims below and does not establish a fix for the
native serial-driver crash. `ReferenceOnly` uses the same acquisition path with
one slice. The function requires an idle ScanImage with stacks initially off
and one frame per slice.

```matlab
result = calibrateStageImage(hWP, [], ...
    'ImagingPower_pct', imagingPower, 'SliceInterval_s', 2);
```

## Native driver crash investigation

A crash dump from 2026-11-24 identified an access violation in ScanImage's
`AsyncSerialMex.mexw64` during MATLAB event processing. It did not identify
the device or establish which calibration operation, if any, triggered it.
The calibration has since been changed to fixed-focus 2-D GRABs, with no Z
queries, Z commands, or stack-configuration writes, including metadata helpers.
Synthetic tests do not validate native driver stability. Do not repeat the
full calibration to diagnose this fault.

Restart ScanImage and verify a normal manual single-plane GRAB works first.
If normal acquisition works, a limited diagnostic is available using
`'ReferenceOnly',true` with the normal explicit imaging power. It requests one
reference GRAB, no XY movements, and returns. It uses your existing fixed-focus
2-D acquisition settings and is not hardware-free. This change does not prove
the serial-driver crash is fixed. A native crash bypasses MATLAB exception
handling and cleanup.

Startup and hardware checkpoints are flushed to
`fullfile(tempdir,'waypoint-stage-image-calibration.log')`. The file is reset
at function entry, so absence of an updated log means the function did not
reach its entry checkpoint. Preserve this log with any new crash dump before
retrying. Set imagingPower numerically rather than using an `input` prompt.

Place one stable, unique, high-contrast feature near the image center. Focus
at the zoom used for ablation. Use a fixed calibration sample; a changing or
bleaching feature can invalidate tracking. Select normal single-ROI imaging,
at least one saved channel, stack acquisition disabled, one frame per GRAB,
and stop ScanImage before starting. Existing user
functions must not independently move the stage or change acquisition settings.

Run from the WayPoint repository with WayPoint and ScanImage open:

```matlab
% Run from the repository root, with WayPoint already on the MATLAB path.
addpath(fullfile(pwd,'userscripts'),fullfile(pwd,'calibration'));
% hWP is your open WayPoint app handle. Set imagingPower to your established
% numeric imaging power before running the command below (no input prompt).
result = calibrateStageImage(hWP, [], 'ImagingPower_pct', imagingPower);
% Or supply the center you are already at:
% result = calibrateStageImage(hWP, [centerX centerY], ...
%     'ImagingPower_pct', imagingPower, 'Radius_um', 30, 'Repeats', 3);
```

An empty center uses fresh measured XY. A supplied center must match current
XY within 2 um; the routine does not initially travel to an arbitrary center.
After the first image, draw a tight box around the feature and double-click
to accept it. All subsequent imaging and movement is automatic. The first
saved ScanImage channel is used. Image Processing Toolbox is required.

The default excursion radius is 15% of the nominal FOV **per axis**. Diagonal
excursions have sqrt(2) times that radial distance. Radius is capped at 30%
of nominal FOV per axis to help retain the feature. Increase it only while
keeping the whole feature in view. The nominal FOV itself may be miscalibrated;
tracking failure stops the run and retains partial data.

Tracking requires a unique correlation peak. `MinPeakMargin` is therefore the
hard stop criterion. `MinCorrelation` is retained as a quality warning: an
otherwise unique location can have lower absolute correlation when brightness
or background changes between GRABs. Low-correlation samples remain in the
saved records for review.

The run captures approximately 147 images with default settings:

- A 5-by-5 grid in forward and reverse traversal order, for scale, rotation,
  nonorthogonality and position-dependent mapping errors.
- Eight approach directions, two travel distances, two repeated cycles
  with reversed direction order. Each excursion returns to center.
- An early and delayed image after every return, for settling/creep.

The native stage settle setting is followed by `Settle_s` (default 0.3 s).
`LateDelay_s` (default 1 s) is an additional delay **after the early GRAB**;
actual intervals include acquisition time and are saved. These measurements
cannot resolve motion faster than a frame or faster than the initial settling.
The stage commands are absolute and never retried: retries would contaminate
the approach history. XY and stage session are checked, focus stays where you
set it, and zoom changes stop the run. The routine never queries or commands Z
and never writes stack settings. It checks that stack acquisition stays disabled.
The routine uses your explicit imaging power; it never issues ablation playback.

Close the progress window or press STOP to cancel. The beam is blanked for
movement and on exit; acquisition settings are restored. Cancellation and
failure stop at the last position without a return move. A successful run ends
at center. ScanImage logging counters may advance during these saved GRABs.

Each run saves TIFFs, `calibration.mat`, measurements and summary CSVs under
the daily experiment's `log/stage-image-cal-...` folder. `SaveDir` overrides
the parent folder. Partial measurements are saved as the run progresses.

`result.fit.StageToImage_px_per_um` uses the row-vector convention:

```matlab
deltaFeaturePixels = deltaStageMicrons * result.fit.StageToImage_px_per_um;
```

Image X increases rightward; image Y increases downward. Feature motion already
includes the apparent reversal caused by moving the sample under the objective.
The fit includes linear time drift; controller-reported and requested positions
are both saved. The primary mapping uses requested stage travel, representing
the mapping needed by the current planner. The controller may not independently
measure physical sample position, so its telemetry alone cannot verify backlash.

`Returns` groups early center-return residuals by approach direction. Opposite
direction means reveal apparent reversal error; within-direction spread measures
repeatability. This is an estimate containing backlash, hysteresis, drift and
tracking noise, not an isolated mechanical backlash measurement. Use the raw
records to compare travel distances and cycles. `Settling` contains early-to-late
image motion expressed in equivalent stage microns; it still includes drift.

Affine and cubic spatial fits use leave-one-grid-location-out prediction errors.
`CurvaturePreferred` is a heuristic (at least 20% lower held-out RMS), not proof
of optical distortion. Grid residuals can also include stage errors. The field
outside the measured area is uncalibrated; do not extrapolate a correction there.

This measures **stage-to-image**, not the custom ablation galvo-to-sample mapping.
It cannot establish why a laser circle looks angular. That requires examining the
actual circle vertices and playback, then measuring laser-written patterns at
several radii/locations and scan speeds on an appropriate calibration target.
A symmetric angular circle can reflect polygonal input, nonlinear mapping,
scanner dynamics, or the material response. No correction is applied by this tool.

Synthetic verification, without hardware:

```matlab
addpath(genpath(fullfile(pwd,'WayPoint','calibration')));
addpath(fullfile(pwd,'WayPoint','tests'));
testStageImageCalibration;
```
