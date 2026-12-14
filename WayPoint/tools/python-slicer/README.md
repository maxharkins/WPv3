# WayPoint Python STL backend

Filled STL Slice uses Trimesh for mesh-plane intersections and Shapely/GEOS
for polygon construction, hole parity, whole-hatch clipping and row connector
checks. It returns the existing calibrated MATLAB tile/path plan. Contours-only
mode keeps the existing MATLAB contour planner. No acquisition, PMT, serial,
stage or beam API is available to the worker.

The worker runs as a separate process. MATLAB writes transformed vertices and
faces to a temporary MAT file and reads the completed MAT result. Both files
are removed after the job, even when archived scan logging is off. The files
are transport, not the working cache. Large plans automatically use disk
geometry layers in `build/scan-cache/paths`; the returned plan contains layer
filenames and counts, not all path arrays. At Start, all distinct directed
stroke waveforms are prepared before movement or exposure. Normal runs use a
buffered packed binary cache plus one metadata index in
`build/scan-cache/prepared-v2`, rather than a MAT file per stroke. Unoptimized
XY with software beam control uses direct calibrated scanner conversion; the
ScanImage stimulus route remains for synchronized beams and AO optimization.
Options and optical context are validated once per object. Playback reads one
finished waveform while blanked. Exact geometry keys deduplicate strokes.
Completed direct-XY waveforms persist across runs when calibration, timing,
outputs and generation code match. XYZ placement and software-controlled power
do not invalidate tile-local XY samples. Guided recovery retains its existing
per-waveform cache format. No approximate shape matching is used.
Interrupting the MATLAB adapter terminates its own Python worker.

The million-raster-interval RAM limit does not apply to disk-backed plans.
Field bounds and movement guards still apply. Working disk files are separate
from optional archived logs: geometry remains available for inspection/reuse;
run-local waveform files are removed when archived logging is off, while reusable
direct-XY caches persist independently of archived logging. Do not delete caches while
a prepared plan refers to them. Free space is checked before and during waveform
preparation. Missing or corrupt waveform files stop execution with beam blanked.

Completed large geometry plans are indexed under `build/scan-cache/plan-index`.
Cache matching checks the full normalized mesh, geometry settings and worker
source version. Translation updates tile/sample coordinates without rebuilding
local paths. Power and speed are taken from the current recipe when new
waveforms are prepared, not from the geometry cache.

Full-size Keplerian verification: 8500 x 4000 x 3550 um, XY 0.8 um, Z 2 um,
10x zoom 1. The disk plan has 45 XY fields, 1776 planes, 18,226,790 hatch
intervals, 20,934 stroke executions and 17,412 distinct directed geometries.
Geometry uses 983,947,392 bytes; cached import through MATLAB took 1.50 s.
Two-channel double AO exposure samples alone are estimated at 78.85 GB after
exact reuse (118.28 GB with a third synchronized beam channel); preparation
checks available space and requires a margin. Full-size hardware waveform
generation and exposure have not been run. The existing 800 um Z guard remains
and will reject the 3550 um span at hardware Start until that separate motion
policy is addressed.

Install/recreate the isolated environment from the WayPoint directory:

```powershell
.\tools\setupPythonSlicer.ps1
```

Pass `-PythonExe C:\path\to\python.exe` if necessary. Pinned dependencies are
in `requirements.txt`; installation changes only `build/python-slicer-env`.

Geometry conventions:

- Imported scale, rotation, XY placement and Min/Max Z alignment are already
  applied before transfer. Coordinates stay in micrometers.
- Z planes include both ends, with interior endpoint probes as in the MATLAB
  slicer. Maximum Z spacing is the requested step.
- Mesh-wide field centers are fixed across Z. Each field scans all object
  geometry within its full FOV. Centers are separated by FOV minus the
  requested overlap, so overlapping object regions are exposed by both fields.
- Holes and nested shells use even/odd parity. Independent geometry paths are joined at playback with beam-on connectors
  commanded at 1000 mm/s within the same field and Z plane. Each connected island gets its own row grid/connectivity;
  different island Y grids are never interleaved. Straight row turns are used
  where contained; otherwise eligible same-ring boundary arcs include every
  intervening polygon vertex and stay inside the neighboring-row strip and
  owned tile. Connector checks use the existing 1e-7 um boundary tolerance.
- Open meshes are rejected. Self-crossing sections are noded by GEOS and
  classified by parity, and repaired plane Z values are returned and warned.
- Zero-area leftover lines may be removed only when their total length per
  plane is <=10% of the smaller XY/Z sampling step. The measured maximum is
  included in the warning and statistics. Larger leftovers fail; a bounded
  adjacent-plane probe may resolve near-coplanar degeneracies and is recorded
  in `SliceProbeOffsets_um`. Review repaired geometry before exposure.

`cfg.MeshSlicer='matlab'` explicitly selects the older planner for comparison;
there is no silent fallback if the Python backend fails.

Tests and full round-trip benchmark:

```powershell
.\build\python-slicer-env\Scripts\python.exe tools/python-slicer/test_slice_mesh.py
.\build\python-slicer-env\Scripts\python.exe tools/python-slicer/benchmark_mesh.py C:\path\mesh.stl --output build/mesh-benchmark --longest 1200 --xy 0.5 --zstep 2
```

In MATLAB, `testPythonMeshBridge` verifies the real process boundary and
existing plan consumers; `testDesignMeshVolume` checks cavities, placement,
field clipping and open-mesh rejection through the default backend.
`testDiskBackedScan` checks lazy layer reads, exact reuse, timing equivalence,
mixed inline/disk scenes, blanked playback reads, failure handling and cleanup.
`testPythonKeplerianStrokes(file)` reproduces the actual 300 um Keplerian
model at 2 um XY and 4 um Z: layer 12, Z=-43.069852 um, has two source
strokes joined into one beam-on waveform; the sequencer blanks after the layer.
`wpBenchmarkPythonSTL(file,1200,.5,2)` measures STL import/scaling and the
actual MATLAB/Python plan transfer and time estimator without connecting to hardware.

Verified violin benchmark (2026-12-07): 749,344 triangles, dimensions
420.94 x 227.03 x 1200 um, 0.5 um XY, 2 um Z, calibrated 10x zoom-1.3 field.
601 Z planes, one fixed XY field, 210,321 raster segments. MATLAB round trip
including input/output validation was 20.19 s; STL import added 2.26 s and
the existing estimator took 0.76 s (about 23.3 s combined). This excludes
hardware waveform generation and exposure. Geometry repairs were reported
on 99 planes; maximum removed zero-area line length was 0.04161 um per plane.

After the continuous-island/boundary-turn correction, the same Python violin
round trip measured 25.10 s, with strokes reduced from 70,913 to 7,715 across
all 601 planes. The Keplerian regression's complete 33-plane MATLAB/Python
round trip measured 1.69 s; its pictured layer is exactly two strokes.
