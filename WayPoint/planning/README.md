# Shared stage planning

`getScanPlan(geometry, fieldSize, overlap, scanType, zLevels, startXY)` builds
hardware-free plans. All distances and coordinates are microns. `fieldSize`
is the supplied usable square field side; this module applies no hidden optical
margin or calibration. `startXY` defaults to `[0 0]`.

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

```matlab
plan = getScanPlan([0 0 250 80],100,20,'extrusion',[0 2 4]);
plan = getScanPlan(object.Quantization,100,20,'volume');
plan = getScanPlan([0 0 250 80],100,20,'mosaic-stack',[0 2 4]);
```

Ablation uses exact rectangle-area greedy coverage with redundancy removal,
a coarse-grid fallback, and nearest-neighbor / bounded 2-opt stage ordering.
Coverage considers every layer's XY footprint, without raster expansion.
The heuristic does not guarantee the global minimum number of fields or route.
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

Run the hardware-free regression from the repository root:

```matlab
addpath('WayPoint/tests'); testStagePlanning
```
