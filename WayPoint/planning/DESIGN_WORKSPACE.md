# Design workspace

## Reusing a prepared scanpath

After **Slice**, choose **File > Save Scanpath…** to save the complete prepared
queue as one portable MAT file. Disk-backed mesh layers are embedded in the
file, so the original mesh-slicer cache is not needed on import. Scene Save/Open
continues to save editable designs separately.

**File > Import Scanpath…** replaces the scene with the saved objects and makes
their prepared geometry ready to run without slicing again. The saved objective
and calibration must match the selected profile. **File > Move Scanpath…**
applies incremental X, Y, and Z offsets in microns to the entire prepared queue.
Tile-local raster coordinates, layer order, and beam blanking remain intact.
Normal hardware bounds and depth checks still run when Start is pressed.

Power and scan-speed edits in the ablation panel retain prepared geometry and
refresh the duration estimate. For continuous strokes, exposure-edge speeds
change while connecting travel edges retain their travel speed. Hardware
waveforms are prepared at Start using the current execution settings; they are
not imported from the file. Geometry, XY spacing, Z interval, tile overlap,
objective, or calibration changes require slicing again. To preserve a prepared
path while repositioning it, use Move Scanpath rather than editing object geometry.

Hardware-free regressions: `testSavedScanpath` and `testSavedScanpathUI`.

Filled STL slicing scans the object within each full ablation FOV. Adjacent
field centers are separated by FOV width minus the requested tile overlap, so
object geometry in the overlap is exposed once by each field. Re-slice old
plans to apply this behavior; imported saved scanpaths retain their geometry.

## Faster waveform preparation

Normal unoptimized XY scans with software beam control prepare directly through
the scanner's calibrated position-to-voltage mapping, preserving the existing
sampling, timing, positioning hold, and travel/output-range checks. A reusable
preparation context avoids parsing options and loading optical preferences for
each stroke. Synchronized beams and AO optimization retain the ScanImage route.

Prepared samples are buffered into a packed binary cache plus an index under
`build/scan-cache/prepared-v2`. Direct XY caches persist across runs and match
exact stroke geometry, speed, optical/scanner calibration (including the full
position LUT), outputs, and generation code. Moving the prepared path in XYZ
or changing software-controlled power can reuse XY voltages. Waveforms are still
fully prepared before playback starts. Guided recovery keeps its existing format.

`testFastWaveformPreparation` exercises the new context, packed cache, timing,
calibration invalidation, and corruption guards without hardware.
`wpBenchmarkViolinPreparation(file)` measures new cold preparation and cache
reuse at 3350 µm longest dimension, 80 mm/s, 40%, 0.6 µm XY, 1.8 µm Z,
Min Z −386.3 µm, and 10 µm tile overlap, using the selected objective/zoom.

WayPoint opens directly into Design. The main window stays hidden.
For the full app without hardware, start MATLAB with WayPoint on the path, run
`hWP = WP(Debug=true)`. You can also open the standalone
editor with `wpOpenDesignWorkspace([])`. In either offline mode, Start
simulates playback and Grab mosaic is disabled.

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

The ablation panel now shows a persistent run-state banner: **Preparing**,
**Running**, **Pause requested**, **Paused**, **Resuming**, **Completed**,
**Cancelled**, or **Failed**. Preparing includes parameter saves, readiness
checks and waveform construction; it is not a playback start. The actual
workflow start time is recorded when prepared playback begins, including
positioning. This is a workflow indicator, not a measured laser-output sensor.
Paused is confirmed only at a blanked finite-waveform boundary. End time and
finished-stroke counts remain visible after completion, cancellation or failure;
an interruption is never labelled Completed. Successful completion shows a
notification and sounds a beep. Simulated runs are explicitly labelled.

To load updated controls without restarting ScanImage, while both acquisition
and the WayPoint scan are stopped, run `wpRefreshDesignView`. It rebuilds the
Design window, retains the in-memory scene and scan plan, and preserves the
unsaved-scene flag. Window undo history is reset. A hosted window also retains
its last terminal run result when refreshed.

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

Select an object to edit its scan speed, power, XY resolution, Z interval, and
tile overlap. Select multiple objects and use **Group scan settings** in the
right-click menu to copy the first selected object's settings to the group.
Further recipe edits apply to the whole group. **Ungroup scan settings**
keeps each object's current values and lets you edit them independently.
Object settings and group membership are saved with the scene.

Drag rows in the **Objects** list to change execution order. The numbers update
to match the new order. Use Delete or Backspace to remove the selection.
Copy, paste, and duplicate use Ctrl (Windows) or Command (macOS) with C, V,
and D, or the **Edit** menu. Copies stay within the Design window, keep their
current scan settings, and start outside the original settings group.

Click **Slice** to prepare all objects. Open **Debug → Inspect scan plan…**
or use the canvas toolbar to browse any prepared object, tile, and Z layer.
The inspector shows the prepared recipe and plots the tile-local strokes
with start and end markers. Click **Start** to run the prepared queue.

Channels fill the cylinder with lengthwise serpentine sweeps per tile and Z layer.
Sweeps meet at a shared seam where tile fields overlap. Circles
use their Fill/Stroke settings. Enable **Fill** on a polygon to rasterize
its interior. The beam blanks between raster groups when a turn would cross
a hole or concave edge. Polygons with Fill disabled and imported meshes
expose slice contours, including inner hole boundaries.

Slice freezes the effective settings and paths for each object. Edits to
the scene or recipe require a new Slice. Start runs one object through all
its tiles and Z layers before moving to the next in scene order. Overlapping
objects can expose the same region in separate passes. A failure or cancellation
stops the queue. The inspector shows each object's run status after Refresh.
Channel volume records use the `design-volume-` prefix. Contour records use
`design-contour-`. Both use the calibrated ablation field at the Design zoom,
independently of ScanImage's imaging zoom.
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
stroke without fill uses concentric passes. Both use the object’s XY resolution. Beam-center paths are inset by the beam
radius so the footprint follows the requested disk/ring boundaries. A stroke
cannot be thinner than the beam; width 0 uses a single contour automatically.
Large objects are split into nonoverlapping XY tile regions, without exposing
connectors between them.

The separate two-point channel planner remains available for its existing
filled-channel workflow.

## Open investigation: playback coordinate discrepancy (2026-12-05)

The main UI's `scanning/wpPlayLineScanChunk.m` applies
`flipud(chunk.xy + [-55 16])` before calling `playPreexistingPathSIStyle`:
it shifts XY by -55 µm in X and +16 µm in Y, then reverses point order.
Design's `scanning/wpRunChannelPlan.m` passes its planned tile-local paths
to the same player without that shift or reversal. This difference is
suspected to be unintended; its calibration/history and physical alignment
need investigation before deciding which behavior is correct.

Recorded at the user's request. Do not change either playback behavior yet.

`testDesignWorkspace` exercises geometry, transforms, extrusion closure,
save/load, SVG validation, measured image planes, UI state and channel handoff
without hardware. `testDesignContours` covers outline-only geometry, holes,
single-plane plans, tiling, blanking, failures, cancellation and the complete
Review/Start flow with a fake adapter. `testChannelPlanner` covers the existing
filled-channel executor.

### Scan speed and timing

Design recipes store finite positive ScanSpeed_mm_s (default 80 mm/s). XY resolution (default 0.8 µm) controls sampling and fill spacing independently. DTI (dwell time index) at 500 nm is read-only: 0.5 / speed in milliseconds (80 → 0.00625 ms; 1 → 0.5 ms; 10 → 0.05 ms). Hatch spacing can change path length and duration, but never this DTI.

Legacy recipes convert each object's XYResolution_um / PDT_ms before inheriting defaults; explicit speed takes precedence. Design Advanced Settings exposes zoom and Z order. The saved internal beam diameter (or 0.8 µm default) still defines circle footprints.

Speed-based playback uses uniform arc-length samples with period L_um / (N × 1000 × speed). Traversal takes distance_um / (1000 × speed); setup, holds and stage motion are separate overhead. Standalone dwell controls retain their behavior. Uniform speed describes commanded traversal; physical tracking remains subject to scanner dynamics.

### Saved scan parameters

Pressing Start with hardware connected saves the entire Design queue, scene geometry, object recipes, defaults, advanced settings, app settings, and derived DTI values to the daily experiment folder's metadata directory. Each object also saves its full plan, stage state and bounds, starting Z, beam/playback settings, hardware channel information, and app settings before movement or exposure. After preparation, a second snapshot adds the actual AO waveforms, sample clocks, timing statistics, and calibration model before execution begins.

Each snapshot has a full-fidelity MAT file and readable JSON companion. The event log in log/ links these files and records playback statistics, progress, failures, and completion. A result MAT file alongside the parameter snapshot stores measured movement and timing records. Snapshot writes are required: a write failure prevents that scan from proceeding. Offline previews/simulations do not create hardware run records. Legacy PDT_ms fields remain readable for importing older scenes; the Design label and playback statistics use DTI500nm_ms.


## STL import, placement and volume slicing

Use **File > Import** and select an STL. Design now calls the same
`parseSTLFile` and `applyScaleRotateAndCenter` pipeline as the older Main UI:
confirm the physical longest dimension or scale factor, then use the existing
3-D rotation / lay-flat preview. The subsequent **Mesh setup** preview offers
center X/Y, uniform scaling, a single Min Z or Max Z anchor, and slice mode.
Apply commits the geometry; Cancel leaves the scene unchanged.

For example, select **Max Z** and enter 150 um to put the deepest mesh extent
at sample Z=150 without changing mesh height. **Min Z** instead places the
smallest sample Z at the entered value. Sample +Z points downward, so the
labels avoid ambiguous physical top/bottom terminology. Selecting the anchor
alone does not move geometry. Only one Z extremum is constrained at a time.

After import, drag the mesh in XY or select **Mesh setup...** for numeric
XY placement, rescaling and 3-D rotation. The right panel provides a Z-anchor
selector and one depth field. Geometry edits support undo/redo, save/load,
and invalidate the prepared scan plan.

New STL imports default to **Filled volume**. Volume slicing uses the shared
triangulation slicer, raster-fills each cross section at the chosen XY spacing,
preserves nested cavities and disconnected regions, and tiles within the
selected objective's ablation field. Raster turns are checked against the
cross-section region. For every object type, independent strokes within the same
field/Z are joined with beam-on connectors commanded at 1000 mm/s. These fast
connectors can cross gaps or cavities. The beam blanks for stage/Z moves and
at the end of each layer, cancellation, or failure.
Z spacing is no greater than the requested interval and includes the mesh
extrema (end sections are sampled just inside the surface). Closed manifold
meshes are required for filled volumes. **Contours only** remains available
for outlining; existing saved meshes retain their previous contour mode.

Hardware-free focused regressions: `testDesignMeshVolume` and
`testDesignMeshUI`. The latter exercises the actual shared scale/rotation
dialogs, staged Apply/Cancel, XY placement, and single-extremum Z anchoring.
# Optional scan files

Filled STL planning defaults to a separate Python Trimesh/Shapely process.
GEOS clips an entire hatch set per region, preserves holes using even/odd
parity, and checks row connections in batches. XY fields stay fixed across Z.
Connections outside the region remain separate source strokes; playback joins
them with the same fast beam-on connectors as contours, polygons and circles. Python uses
temporary MAT exchange files even with archived logging off; they are deleted
after slicing. Large STL paths and prepared waveforms use a separate disk cache;
all waveforms are prepared before movement, and one waveform is loaded while
blanked during playback. Exact duplicate strokes share one file per run. The
million-interval RAM cap does not apply to disk-backed plans. See
tools/python-slicer/README.md for dependencies, geometry
repair tolerances, tests, and the explicitly selected MATLAB comparison path.

Advanced Settings includes **Save scanpaths, waveforms and run logs to disk**,
off by default. Preparation builds all per-object playback waveforms before
that object's playback starts. Playback loads its working waveform cache,
not the optional archival snapshots. With logging off, Design queue,
parameter and playback snapshots, JSONL run logs and result MAT files are skipped.
Live progress, timestamps and cancellation remain available.
