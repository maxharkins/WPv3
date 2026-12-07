# Two-point channel ablation

## Temporary preset — review later

REMINDER: These are the user's temporary settings from 2026-11-23. Revisit
the preset before future experiments; these are not universal calibrated values.
The planner displays this reminder. No scheduled reminder date was specified.

- A XY: (-11062, -27529) um; B XY: (-10657, -30938) um.
- Start/end center Z: 125 / 125 um; diameter: 30 um; Z spacing: 5 um.
- Tile overlap: 10%; beam overlap: 20%; beam waist: 0.8 um.
- Dwell: 0.75 ms; ablation power: 100%; legacy software beam timing enabled.
- Before/after imaging disabled; imaging zoom: 1.3; imaging power: 40%.
- Imaging Z spacing: 5 um; full-channel Z imaging disabled.

Preset endpoints are requested absolute coordinates, not newly captured
measurements. Set A/B buttons replace them with current measured locations.

Open **Two-point channel ablation...** in WP's Image Tiling Settings or from the
stage readout's right-click menu. The standalone entry point is
`wpOpenChannelPlanner(hWP)`.

1. Move to the first location and select **Set A: current XY**.
2. Move to the second location and select **Set B: current XY**.
3. Set start/end center Z, channel diameter, Z spacing, overlaps, dwell, and power.
4. Configure before/after imaging (separate mosaic zoom, default **1.3**, power,
   Z spacing, and full-channel Z range or center-plane imaging).
5. Select **Preview path**, inspect the footprint and settings, then **START WORKFLOW**.

**Image BEFORE only** and **Image AFTER only** capture a mosaic without ablation.
The workflow captures the selected before mosaic, ablates, then captures the
selected after mosaic. Both imaging phases use the same generated rectangular
coverage and Z sampling. Acquisition failure stops progression; a failed before
mosaic never advances to ablation. Imaging uses native motor-driven slow-Z stacks:
one volume per XY tile, with a single GRAB for the whole imaging phase.
A synchronous `sliceDone` listener checks the volume counters and moves XY after
the final slice, before ScanImage triggers the next volume. Every tile repeats
the same Z series. With full-channel Z disabled, this series spans the two
endpoint center depths (one plane for a level channel); enabling it also adds
the channel radius above and below. Imaging Z spacing sets the maximum slice
spacing. Tilted channels no longer start separate GRABs for different tile
depths. Fast Z is never
accessed or configured. Existing frame/channel settings are retained.
Zoom, power, slow-stack configuration, logging
state and filename settings are restored after imaging, including failure.

Images go to the normal daily experiment `raw` folder; manifests go to `log`.
Names identify the channel run, before/after phase and native volume group. Native TIFF
metadata is retained and custom metadata records actual zoom/FOV, measured
Prior X/Y, measured ScanImage sample Z, requested XYZ, channels, phase and tile.
Native frame numbers map every TIFF page to its volume, slice and measured XYZ;
multi-channel pages keep their native metadata. Overview projections are updated
after each native GRAB finishes; slice progress updates during acquisition.
`saveScanImageMetadata` supplies the measured XYZ/zoom snapshot. Before/after
overview windows display stage-positioned first-channel max projections; these
are previews, not image-registered stitching. Right-click for **Clear image
overlays**, which never deletes saved files.

Marks use fresh, idle, measured controller XY. Each mark initially captures the
current ScanImage zeroed sample Z. Center depths are positions relative to that
sample zero, not raw motor axes coordinates or the channel's top edge. WP's
cached Z is synchronized from queried `samplePosition(3)`. Z moves use
`moveSample(..., false)` (blocking) and are checked against a forced hardware
Z query in the sample frame before exposure. A mismatched readback is polled
for up to 5 seconds (0.1 um tolerance), without replaying the move; persistent
mismatch stops the run with the beam blanked. Equal depths produce a
level channel; different depths tilt the centerline. Controller reconnection
invalidates the mark sessions and requires recapturing both points.

The geometry is a circular 3-D cylinder with perpendicular flat end caps. The
planner uses the calibrated central galvo field at zoom 1.3, splits long channels
into overlapping stage tiles, and rasterizes horizontal Z slices. Playback
commands galvo angles directly and leaves the ScanImage imaging zoom alone. Diameter
must fit within the FOV with a 10 um margin. Beam overlap controls raster/sample
spacing; tile overlap controls repeated coverage at tile seams. Overlap regions
receive repeated exposure, so power and dwell must be chosen accordingly.

The preview is decimated for rendering; full raster segments are retained in
the plan. Each tile's Z layer plays as one continuous serpentine waveform,
with connectors inside the convex plane slice of the channel. There are no
periodic sweep-count or duration splits within a layer.

The executor blanks before all XY/Z moves, waits for the specific confirmed XY
move and settling, checks Z readback, rechecks XY before each finite waveform,
and blanks after playback. Pause and cancel take effect at layer waveform boundaries.
Transient stale telemetry first waits up to 10 seconds for refreshed state.
Absolute positioning can retry up to three times after stopping and confirming
fresh idle state. Relative moves and laser exposures are never replayed. Persistent
faults and hardware limits stop progression. There is no automatic return or homing.
Zoom changes during execution fault the run.
Manual Z changes while paused are restored to the pre-pause zeroed sample Z
on resume, with the beam blanked and blocking readback confirmation. Ablation
also restores the planned layer before the next finite exposure if Z changed.
Motor/readback failures still stop the run.
The stage's optional software bounds and 800 um Z delta guard are checked before movement.
The initial benchmark's +/-10 mm travel box is disabled in normal operation.

Legacy software beam timing is enabled by default. If beam and XY use different AO devices,
**Use legacy software beam timing** permits software-timed fallback, matching
the fallback available in the existing playback function. This uses software
beam timing rather than hardware-synchronized blanking. The selected setting is
saved in the plan. Incompatible timing is rejected before stage movement.

Each run saves a MAT record under the daily experiment's `log` directory:
full geometry, planned segments, exposure settings, confirmed XY moves and
session IDs, Z readbacks, progress, timestamps, and final status. Manual WP XY
commands are blocked while the run owns the scan lock.

Validation: `testChannelPlanner` exercises geometry (including tilted and
reversed directions), FOV bounds, tile coverage, blanked movement, continuous layer
exposure, cancellation, and waveform-failure cleanup using fake hardware.
The panel, mark callbacks, and preview are also exercised against a simulator.
Actual laser ablation and physical channel dimensions have not been tested.
`testChannelMosaic` uses simulated XY and fake ScanImage to write actual test TIFFs
inside the build directory, checking measured XYZ/zoom metadata, native metadata
preservation, before/after capture, setting restoration and failure cleanup.
It also checks one native GRAB per phase for shared-Z tiles and recovery from an
intentionally stale MATLAB telemetry cache. `testChannelRecovery` checks absolute
retry and immediate hardware-limit failure. These tests use simulated hardware;
native microscope acquisition still requires on-system validation.
