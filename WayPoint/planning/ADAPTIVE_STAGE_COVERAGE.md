# Adaptive STL ablation stage coverage

STL ablation uses geometric set cover to select fields and an open route to
visit them. Image mosaics retain their rectangular grid and acquisition order.
TXT/node imports, G-code, and channel plans retain their existing planners.

## Planning

Click **Plan ScanPaths** after importing the STL and choosing zoom, overlap,
beam waist, and Z spacing. All generated slices contribute their planned fill
strokes to coverage. The planner selects candidate fields, removes redundant
fields, checks full-stroke coverage, and improves stage travel order. XY stage coordinates
are in world space; beam paths remain relative to each field center.

The STL algorithm uses greedy marginal stroke-length coverage followed by redundancy
removal, nearest-neighbor ordering, and bounded 2-opt. It does not guarantee
the global minimum number of fields or minimum route. Route cost currently
uses distance rather than measured stage acceleration or settling time.
Coverage verification subtracts field intervals from every complete horizontal
stroke, with the same 1e-9 um zero-length tolerance as the clipper. It does not
sample endpoints or union slice polygons. Identical stroke rows across Z are
deduplicated for coverage only; every requested Z slice is still executed.
The separate polygon-coverage utility remains available for polygon inputs.

## Planning performance

Tile fill ordering uses direct scanline sorting, reversing X order on
alternate rows, rather than rebuilding nearest-neighbor search indices for
every stroke. This keeps the same clipped fill intervals and overlap
ownership, while changing their visit order and connecting legs. It does not
change the adaptive stage route or introduce a different fill pattern.

Slicing gathers triangle coordinates once, filters triangles by their Z
intervals, and calculates each edge intersection once. Contour stitching uses
a compact integer adjacency graph with preallocated buffers; it does not
build a containers.Map or grow a polyline one vertex at a time. Scanline
intersections use vector operations with the existing half-open vertex rule.
The generic point-tour function remains available for other workflows.

Offline, unprofiled comparisons on the sinusoid fixture measured a
2,000-stroke tile at 1.746 s before versus 0.0013 s after this optimization,
and three slice planes at 1.634 s versus 0.0368 s. The complete slice output
matched the preserved baseline exactly. Full builds measured 1.22 s for
21 layers / 12 fields and 6.41 s for a taller 122-layer / 5-field fixture.
These are fixture measurements, not runtime guarantees for other meshes.

## Overlap exposure

Open **Design > STL ablation overlap…**:

- **Repeat only the configured overlap width** (default): zero Tile Overlap
  assigns shared fill strokes to one field. Positive Tile Overlap permits
  repeated fill only along the requested seam width in microns.
- **Expose each region once**: shared fill strokes have one owner even when
  positive overlap is requested for field coverage.

Adaptive FOV footprints can intersect by more than the requested overlap.
Exposure ownership is partitioned separately so that incidental intersection
does not automatically cause repeated fill. At positive configured overlap,
the planner partitions conservative coverage cores, expands each ownership
region by half the requested width, and clips it to the physical FOV.
Rectangle fragments are merged per scanline to avoid repeats inside a tile.

Applying a different policy invalidates prepared STL paths. Click **Plan
ScanPaths** again before scanning. This is a session setting:

```matlab
wpSetMeshOverlapExposure(hWP,'once');       % Always single ownership
wpSetMeshOverlapExposure(hWP,'configured'); % Honor explicit overlap width
```

This controls tile fill-stroke ownership. Existing continuous connecting legs
and the beam's finite optical footprint are unchanged; it does not establish
uniform physical dose or blank travel between strokes. Boundary endpoints may
coincide where continuous strokes meet; positive-length raster intervals are
not repeated at zero overlap. Existing independent-contour fill semantics,
including their treatment of holes, are retained.

For the previous rectangular STL stage layout, set
`hWP.Settings.MeshStagePlanner = 'grid'` and replan. The exposure setting still
applies. Reset it to `'adaptive'` to restore adaptive coverage.

## Validation and fixture

`wpRunOfflineRegression` includes adaptive coverage and overlap policy tests.
They use synthetic geometry and fake devices, including thin/branched shapes,
disconnected regions, polygon holes in the standalone coverage solver,
translated multi-Z STL integration, sparse fields, single ownership, and
horizontal/vertical configured seams. Mosaics are checked separately.

For a visual comparison using the sinusoid fixture, from the WayPoint folder:

```powershell
node designs/sinusoid-strip.cjs
```

Then, with source and test folders on the MATLAB path, run
`runAdaptiveStageReview`. The image is written to ignored
`build/adaptive-stage-preview.png`. At zoom 5, zero overlap, beam waist 0.8 um,
and Z spacing 100 um, the fixture used 12 adaptive stops instead of 20 grid
stops, with zero uncovered stroke length. The interval-based implementation
completed that fixture build in 1.74 seconds in an offline run. Hardware
execution is unverified.
