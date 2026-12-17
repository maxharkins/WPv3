# WayPoint stage and scan integration

`app.Stage` is the single cached physical XY client. ScanImage owns Z. There is
no serial stage dispatcher, writable XYZ position mirror, or stack-based scan
execution fallback. The App Designer source and serialized editable-code model
both declare `Stage`.

## Interface

Start the [external worker](worker/README.md), then open WayPoint. Click the cross
icon on the toolbar, or right-click the stage status line and choose **XY stage
controls**. Enter the worker port (default 48231) and shared token. The initial
token comes from `WP_STAGE_TOKEN` if set; otherwise enter it in the panel.
Connection is asynchronous and COMP=0 must be verified by the worker before ready.

The panel provides XY jogs, an absolute user-coordinate XY destination, stop,
disconnect, user-origin controls and independent ScanImage Z jogs. XY readout and
the scene marker follow reported feedback, including external joystick motion.
Invalid/last-known feedback is labeled; the marker is hidden while invalid. Z
readout comes from ScanImage's cached sample position. Manual Z moves query only
ScanImage's Z mapping. No stage property stores or estimates Z.

`Stage.Position` uses controller coordinates. Scene geometry, UI targets and tile
XY use user coordinates; moves add the captured `ZeroOffset`. Setting the user
origin changes coordinates without moving hardware. A changed worker session,
coordinate reference, worker settings revision or user offset during a scan aborts playback. A recovered
reference requires explicit origin acknowledgement through the stage panel.

Connection/origin changes and manual jogs are disabled during scans. An execution-time
lock also rejects manual motion and queued control callbacks while a scan is running. Cancel/Stop
requests an XY stop and aborts active playback through its servicing callback.
Closing WayPoint disposes stage listeners, timers, marker, control panel and the
transport. The worker independently enforces its lease if MATLAB disappears.

## Plan execution

Select a scene object and click **Slice**. This calls `sliceObject` and stores the
prepared plan in `app.hScanPlan` with a snapshot of its object and scan settings.
No hardware is moved during preparation. Start Scan requires a ready XY client
and a prepared plan matching the currently selected object. Changes to the source object, objective or scanning settings
require slicing again. Objects unsupported by `sliceObject` report its explicit
planning error; the removed stack executor is never used as a fallback.

Polygon templates expand over their Z range using the object's scan Z spacing;
image templates use their sample Z; mesh layers retain their physical sliced Z.
StartZStack chooses Deep (descending Z) or Superficial (ascending Z). Each tile:

Before hardware setup, ScanImage acquisition/focus must be idle and every layer
must carry finite binary `PathInfo.LaserOn` metadata. Missing/corrupt laser masks
are rejected before movement; there is no implicit beam-on fallback.

1. Blanks the beam, submits its XY command and waits for that command ID's verified
   completion and settling. Estimated, rejected, cancelled, failed, timed-out and
   unknown outcomes cannot advance acquisition.
2. Moves sample Z using `moveZaxis_fast(app.hSI, ...)`, querying before and after.
   A move of 800 µm or more is refused; readback must match within 0.05 µm.
3. Plays tile-local galvo segments using captured per-object speed and power. The
   per-segment `PathInfo.LaserOn` mask is preserved, including beam-off connectors.
4. Services the worker and checks freshness, settling, tile position, session,
   origin and cancellation throughout finite DAQ playback. NI task polling must
   support `isTaskDone`; an incompatible API fails before starting output. The
   stage is rechecked after waveform construction and before enabling output.

The coordinator stops on the first XY or playback error, blanks the beam and
requests an XY stop. It does not skip uncertain tiles and continue exposing. Scan
state and outcomes are retained in `WPLastScanRun` figure appdata. Scan-running UI
locks are released on completion, cancellation or exception. The latest measured
ScanImage Z remains the only Z state after a run.

The native slicer/raster dependencies and actual Micro-Manager/NI hardware must
still be built/installed and validated on the workstation. Tests use the actual
MATLAB app/client and a simulator or mocked Z/laser devices; they do not validate
physical motion, optical calibration or laser output.

## Verification

```matlab
addpath(genpath('WayPoint'));
testStageIntegration;  % ordering, Z ownership, beam masks, cancellation, errors
testStageUI;           % actual App Designer archive and runtime controls
% With the worker simulator running on port 48231:
testStageUI(48231);    % actual Slice/native planner, TCP, Z sequencing, callback disposal
testPrepareScanPlan;   % extrusion metadata propagation without hardware
```

## Optional hybrid ablation streaming

When **Stream small Z steps asynchronously** is enabled, small
within-tile Z transitions append prepared buffers to one shared-clock output
segment. Each layer ends before Z dispatch; calibrated dark samples bridge the
dispatch call, and the next waveform is queued after it returns, without an
arrival wait. Tile changes and larger Z
gaps stop at beam OFF and await positioning. XY transfer waits use the specific
verified worker result, without an additional settling cycle caused by feedback
jitter. The same NI task objects survive across tile boundaries. See
[streaming details](../../scanning/MASKED_PLAYBACK.md).

The fully verified per-layer path is the default when this option is disabled.
Native imaging mosaics use ScanImage's acquisition settings and retain verified
XY positioning before each GRAB.
