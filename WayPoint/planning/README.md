# Shared stage planning

`getStagePlan(geometry, fieldSize, overlap, scanType, zLevels, startXY)` builds
hardware-free stage plans: field positions, Z levels, and tile-local regions.
It does not generate galvo trajectories. All distances and coordinates are microns. `fieldSize`
is the supplied usable square field side; this module applies no hidden optical
margin or calibration. `startXY` defaults to empty: scanning starts at the leftmost selected field
(uppermost on ties). Supply XY explicitly to select the nearer end of the scanning route.
Imaging mosaics retain their regular serpentine grid order.

Supported scan types:

- `extrusion`: one Nx4 rectangle layer, repeated at the supplied Z levels.
- `volume`: struct layers with scalar `Z` and Nx4 `Rectangles`; each waypoint
  retains only occupied layers. Alternatively pass the native slicer's
  `struct('FilePath', ...)` result. Its file origin and pixel spacing convert
  zero-based rectangle cells to physical bounds, with no additional placement.
- `mosaic`: rectangle geometry's bounding box, a regular serpentine grid, and
  exactly one requested capture Z.
- `mosaic-stack`: the same grid, with every requested capture Z at each field.

Rectangles use `[xmin ymin xmax ymax]`, not pixel starts and widths. Empty
layers use `zeros(0,4)`. Returned `Tiles` have world `XY`, physical `Z`, and a
`Rectangles` cell per Z containing tile-local bounds. Mosaic rectangles describe
full capture fields; ablation rectangles describe assigned object geometry.
Input layer order is preserved, and volume Z values must be unique.

Each tile also returns `RectanglesCenterWH_um`, a cell per occupied Z level of
`[centerX centerY width height]` rows. These are the same clipped, overlap-assigned regions
as `Rectangles`, in microns relative to the FOV center. Center X/Y can be negative,
width/height are positive, and every rectangle stays within ±`fieldSize/2`.
These are rectangle regions, not ordered galvo trajectories. They are not
integer source pixel indices: FOV boundaries may cut through source pixels,
and no rounding or rasterization is applied.

```matlab
tile = plan.Tiles(1);
z = tile.Z(1);
centerWH = tile.RectanglesCenterWH_um{1};
worldCenterWH = centerWH;
worldCenterWH(:,1:2) = worldCenterWH(:,1:2) + tile.XY;
```

```matlab
plan = getStagePlan([0 0 250 80],100,20,'extrusion',[0 2 4]);
plan = getStagePlan(object.Slices,100,20,'volume');
plan = getStagePlan([0 0 250 80],100,20,'mosaic-stack',[0 2 4]);
```

Scanning uses a native C++ backend linked to
[SetCoveringSolver](https://github.com/fontanf/setcoveringsolver). It marks
occupied XY bins of side `(fieldSize-overlap)/4` directly from the rectangle
runs, without forming an exact XY union across Z layers. Candidates cover 4×4
whole bins with their exclusive cores. The sparse incidence graph has exactly
16 candidate memberships per occupied bin. Covering whole bins conservatively
covers all original geometry, including thin features; it may cover extra empty
space or need more fields than a continuous-placement optimum.

The solver runs greedy selection followed by local search capped at 50 ms,
10,000 iterations, or 1,000 iterations without improvement. The time cap applies
to local search, not input parsing, binning, greedy selection, or MATLAB clipping.
A regular-grid cover is retained if it uses fewer fields. Native coverage is
checked independently against every occupied bin. No global optimum or
millisecond end-to-end runtime is promised. More than two million bins is
rejected explicitly rather than silently dropping geometry.

Fields are ordered in serpentine columns starting at the uppermost leftmost
field. An explicit `startXY` selects the nearer end of this route. This avoids
quadratic nearest-neighbor/2-opt ordering for the scanning plan; `getStageOrder`
remains independently callable. `plan.Coverage` reports solver name, candidate
count, occupied-bin count, and native covering time.

Mosaics preserve their grid and acquisition order; their pitch is field size
minus overlap. They include the whole bounding box, including empty interior.

Overlap is the repeated scan seam width. Zero assigns each region once.
Positive overlap partitions exclusive cores of side `fieldSize-overlap`, expands
ownership by half the requested width in each axis, and clips to the physical
field. Incidental field overlap does not add repeated exposure. Internal
fragments are made disjoint so a tile cannot repeat its own rectangle area.
Diagonal ownership boundaries form L-shaped seams: each arm has the requested
width, with square corners (a 20 um corner has a 28.3 um diagonal).
Mosaics capture their entire fields, including the requested shared strips.

`getStageCoverage`, `getStageOrder`, and `getTileRectangles` are independently
callable. They validate inputs and check complete area coverage. Geometry uses
positive-area rectangles; coincident boundaries are not repeated area. Future
raster generation must use a consistent half-open boundary rule to avoid
repeating a raster row exactly on a shared edge. Optical dose and connectors
are outside this geometry planner.

This is the planning API for the current refactor, not a restored legacy UI
callback or hardware playback adapter. It does not mutate scene objects or
own slice files. Native files are streamed into physical rectangle layers,
but the complete rectangle plan is currently held in memory; very fragmented
volumes may require a disk-backed planner later.

Build the scanning backend once from the repository root (CMake, a C++17
compiler, and network access for pinned dependencies are required):

```sh
cmake -S WayPoint/native/stagecover -B WayPoint/native/stagecover/build -DCMAKE_BUILD_TYPE=Release
cmake --build WayPoint/native/stagecover/build --config Release --target wpstagecover --parallel
ctest --test-dir WayPoint/native/stagecover/build -C Release --output-on-failure
```

Only scanning needs this executable; mosaic planning remains MATLAB-only.
Run the hardware-free MATLAB regression from the repository root:

```matlab
addpath('WayPoint/tests'); testStagePlanning
```

## Fast 2D point ordering

`get2DHamiltonianPath(points, startXY)` uses an in-process nanoflann MEX backend
for nearest-unvisited routing plus bounded local improvements. It returns
`[orderedXY, order, info]`, preserving input rows and visiting duplicates
separately. It can order FOV centers or rectangle midpoints without generating
galvo scan lines. It does not alter the stage planner's serpentine route.
See [build instructions and examples](../native/visitorder2d/README.md).

## Cornered rectangle rasters

`getRectangleRasterPath(orderedRects, hatchSpacing, startXY)` expands ordered
`[centerX centerY width height]` rectangles into a single endpoint-only polyline.
Horizontal passes alternate direction; vertical turns connect at the left/right
bounds. Entry corner is selected nearest the preceding endpoint. Rectangle
order is preserved. Connections default to laser on. With
`BlankBeamInLargeJumps=true`, `info.LaserOn` marks only inter-rectangle connectors
strictly longer than `JumpThreshold_um` off. There is no smoothing, timing, sample resampling,
or hardware execution here.

```matlab
tile = plan.Tiles(t);
rects = tile.RectanglesCenterWH_um{z};
[~, order] = get2DHamiltonianPath(rects(:,1:2));
pitch = object.ScanSettings.scan_hatch_spacing_um;
[pathXY, raster] = getRectangleRasterPath(rects(order,:), pitch, [], ...
    HatchOriginY=slices.Header.Origin_um(2)-tile.XY(2));
plot(pathXY(:,1), pathXY(:,2), '-'); axis equal;
```

`HatchOriginY` defaults to zero and is expressed in the same frame as the
rectangles. Lines occur at `origin+(k+0.5)*pitch` within half-open Y bounds.
Using source slice origin minus FOV center keeps the same world-space hatch
phase across FOVs. Integer subdivisions of the slice XY resolution give
evenly aligned passes in each pixel row. Other ratios are supported; a thin
fragment with no lattice line receives one midpoint pass, flagged in
`raster.MidpointFallback`. `RowCounts` and inclusive `VertexRanges` identify
each rectangle's raster; `LaserOn` has one true entry per polyline segment.
Only line endpoints are generated; along-line sampling belongs to playback.

`ConnectorSegmentIndices` contains one segment index per transition between
rectangles: segment `i` joins `pathXY(i,:)` to `pathXY(i+1,:)`.
`ConnectorLengths_um` contains the corresponding actual endpoint distances,
excluding internal raster turns and any approach from `startXY`. Both are empty
column vectors for zero or one rectangle. `JumpThreshold_um` defaults to
5 µm; pass an explicit nonnegative distance to override it.

`sliceObject` retains this metadata in `plan.Tiles(t).PathInfo{k}`, aligned with
`PathsXY_um{k}` and the ordered rectangles. Preview the resulting plan with:

```matlab
plan = sliceObject(object, cfg); % default threshold = 5 µm
showScanPlan(plan);
% Optional threshold in microns, saved with each layer:
plan = sliceObject(object, cfg, JumpThreshold_um=25);
% Or override only the preview:
showScanPlan(plan, JumpThreshold_um=15);
```

The preview selects tiles/layers and marks connectors strictly longer than the
threshold with dashed orange lines and length labels. Its threshold field updates
the overlay without rebuilding paths; **Use plan threshold** restores the saved
per-layer value. Highlighting does not change paths or laser state. This preview
consumes the refactored plan directly; legacy `showScanMapping` still consumes
`Stacks.ScanPaths` and does not use this metadata.

The session settings popup stores `Config.Scanning.BlankBeamInLargeJumps`
(default false) and `JumpThreshold_um` (default 5 µm). The threshold is a
user-selected distance in microns, independent of hatch spacing.
`sliceObject(object,cfg)` uses these scanning settings to build
`PathInfo{k}.LaserOn`; an explicit `JumpThreshold_um` argument overrides the
configured distance.
The mask describes planned beam state only: legacy hardware playback is not
connected to the new plan's laser mask yet. Changing the preview threshold
changes highlighting only; rebuild the plan to change its blanking mask.
