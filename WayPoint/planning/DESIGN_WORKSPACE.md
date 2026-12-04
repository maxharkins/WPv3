# Design workspace

Open **Design → Design workspace** in WP, or run `wpOpenDesignWorkspace(hWP)`.
For hardware-free editing, run `wpOpenDesignWorkspace([])`.

- Select **Channel**, click two endpoints, then edit endpoint XYZ and diameter.
- Select **Polygon**, click vertices, then Enter to finish. Set Z min/max.
- Equal Z min/max creates a single plane, with no extrusion thickness.
- Select **Circle**, click its center and then its edge. Drag to move, drag
  the edge handle to resize, or enter center XY, diameter and Z min/max.
  Circles extrude into cylinders and support duplicate, undo/redo and save/load.
- Circles have **Fill**, **Stroke**, and **Width** controls for actual ablation.
  Stroke width is centered on the nominal circle outline; width 0 keeps the
  existing single beam-width contour. Fill covers the disk, stroke covers a
  ring, and both cover their union without a duplicate border exposure.
  Style survives save/load and undo/redo; scaling a circle scales its stroke.
- Select objects in the list or canvas. Drag to translate; channel endpoints drag independently.
- Scroll over XY to zoom; middle-drag to pan; **Fit** frames the scene.
- **Transform** sets translation, XYZ scale and XY rotation. Channels use uniform scaling;
  change their endpoint coordinates and diameter for other adjustments.
- **3D** provides an orbitable overview. The lower panel is an XZ projection,
  not an optical section. Solid XY lines show the selected Z intersection;
  translucent surfaces show the rest of the volume.
- The Z control changes the viewed section, never the microscope position.
- **Save/Open** roundtrip a MAT scene including its image data. Undo/redo retains
  30 scene snapshots. Closing or opening another file asks about unsaved edits.

## Images and imports

**Capture layer** uses current ScanImage acquisition settings, with measured
Prior XY, calibrated FOV and zeroed sample Z. ScanImage must be idle with stack
mode disabled. It automatically enables saving for this capture and generates
a unique `design-layer-...` filename. It uses the configured save folder, or
today's experiment `raw` folder when none is set. If no experiment root exists,
it uses `WayPoint/captures/YYYY-MM-DD`. Save settings are restored afterward,
including on failure. The command grabs an image; it does not command a stage move.
Channel before/after mosaics also enter the scene, preserving each measured
plane Z. These captures are retained even if the editor has not opened yet.
Image display uses the acquired plane(s) nearest the viewing Z. Image placement
matches WP's existing stage-positioned overview convention; it is not image
registration or a new camera/stage calibration.

Imaging geometry now uses `calibration/imaging-geometry.json`, fitted from
overlapping raw tiles and measured Prior positions. At zoom 1.3 the measured
field is approximately 630.8 × 627.2 µm, rather than the legacy 777.2 µm.
Images display with raw rows running toward decreasing sample Y. The current
data supports a Y reflection and field-size correction, not a 90° rotation
or tile permutation. Imaging footprints scale inversely with zoom for the
normal square ROI. This does not change ablation/galvo calibration. Existing
captured tiles with the old footprint are corrected at display time; raw
pixels, measured XYZ and explicitly sized imported reference images remain
intact.

Choose **Mosaic** in the tool selector, then drag a rectangle (or click two
opposite corners). The canvas previews tile footprints and acquisition order.
The right inspector edits XY limits, zoom, overlap (0–50%), power, Z limits
and Z step. Click the rectangle border to select it again. **Grab mosaic**
acquires the preview with one native GRAB for all XY tiles.
Equal Z limits capture one plane at every
tile; different limits repeat the same slow-Z stack at every tile. Z defaults
to the microscope's current tracked sample depth, independently of viewing Z.
The progress dialog supports cancellation at acquisition boundaries. Captured
planes enter the canvas with measured positions; raw TIFFs and a manifest are
saved in the daily experiment folder under the `design-mosaic-` prefix.
Acquisition uses the existing stage bounds, scan lock and 800 µm Z guard,
and restores ScanImage imaging settings when it finishes or fails.
Fresh stage XY and its FOV outline appear in green, including in empty scenes;
the initial empty view centers on the stage. Updates modify just those graphics
at 2 Hz, without rebuilding the scene. Stale stage telemetry hides the marker.
Mosaic settings survive closing/reopening Designer within WP and are included
in scene saves.

Asynchronous acquisition requires the opt-in continuation hook installed by
`tools/install_mosaic_continuation.ps1 -StackManagerPath <active StackManager.m>`.
It backs up the original source beside the file; restart MATLAB after installation.
The hook defers native next-slice preparation to WP's outer acquisition loop.
Slice callbacks enqueue XY through the existing stage service and return without
waiting; the next slice is released after confirmed move completion. Cancellation
and faults abort acquisition and stop outstanding XY movement. WP does not write
beam AO in a slice callback while ScanImage owns that task.
The hardware event listener only queues completed counters and a snapshot
prepared before exposure. It performs no motor queries, TCP operations, UI
updates, waits or user callbacks. Those run in the outer acquisition service
loop. Native next-slice preparation uses a standalone function; no closure from
ScanImage's hardware callback workspace survives the notification.
Without the hook, mosaic acquisition reports a setup error before changing hardware
settings. Installing this hook changes ScanImage's runtime and requires approval.

STL import asks for microns per source unit. Imported mesh and SVG geometry are
placed at the current canvas center and viewing depth. Reference images ask
for width, XY and Z; they are not converted into ablation masks.

SVG import currently accepts closed polygons, rectangles, and straight
M/L/H/V/Z paths. It rejects curves, transforms, compound paths, definitions,
and unsupported elements explicitly. Flatten curves and apply transforms in
a vector editor first. SVG physical size and extrusion are entered in microns.

## Planning and execution

Add the objects to the scene, then choose **Review** → **Preview path** → **START ABLATION**.
Channels fill the cylinder with lengthwise serpentine sweeps per tile and Z layer.
Sweeps meet at a shared seam where tile fields overlap. Circles
use their Fill/Stroke settings. Enable **Fill** on a polygon to rasterize
its interior. The beam blanks between raster groups when a turn would cross
a hole or concave edge. Polygons with Fill disabled and imported meshes
expose slice contours, including inner hole boundaries.

Review freezes all scene geometry and applies one recipe to the batch. Set
power, dwell, beam diameter, beam overlap and Z step. Recipe edits invalidate the
preview. Start processes objects in scene order through the stage bounds,
position checks, Z guard and scan lock. Overlapping objects are planned
independently and can expose the same region more than once. Pause/cancel take effect after the
current finite stroke. Channel volume records use the `design-volume-` prefix.
Contour records use `design-contour-`. Both use the central galvo field
calibrated at zoom 1.3 independently of ScanImage's imaging zoom.
Vertical circles and polygons share the same tiled XY paths across their Z
planes. Start prepares AO waveforms before the first stage move and reuses them
when consecutive layers of a tile have identical XY paths. Each Z plane still
gets its own exposure. The append-only `.jsonl` run log records timestamped actions and measurements.
Legacy software beam timing reuses one X/Y DAQ task for the run. The log
records task creation and voltage-channel configuration once.

Every independent contour stroke is blanked before travel and after exposure.
Connected edges form one continuous contour per tile and Z plane. A circle
that fits in one field of view is one closed scan, not 96 separate edge scans.
A filled circle uses one serpentine raster per tile and Z plane. A thick
stroke without fill uses concentric passes. Both derive spacing from the
beam diameter and overlap. Beam-center paths are inset by the beam
radius so the footprint follows the requested disk/ring boundaries. A stroke
cannot be thinner than the beam; width 0 uses a single contour automatically.
Large objects are split into nonoverlapping XY tile regions, without exposing
connectors between them. Legacy software beam timing holds the galvos at the first
exposure sample with the beam off before enabling exposure. Review enables the
legacy fallback by default.

The separate two-point channel planner remains available for its existing
filled-channel workflow.

`testDesignWorkspace` exercises geometry, transforms, extrusion closure,
save/load, SVG validation, measured image planes, UI state and channel handoff
without hardware. `testDesignContours` covers outline-only geometry, holes,
single-plane plans, tiling, blanking, failures, cancellation and the complete
Review/Start flow with a fake adapter. `testChannelPlanner` covers the existing
filled-channel executor.
