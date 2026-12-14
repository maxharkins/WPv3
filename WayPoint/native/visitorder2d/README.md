# Fast 2D visit ordering for MATLAB

Uses [nanoflann](https://github.com/jlblancoc/nanoflann), pinned to v1.7.1 commit
`9a653cb243db6a09c94f833b28732b62f033e2b5`. nanoflann is BSD licensed; its
source and license are retained in `build/_deps/nanoflann-src`. This is an
open Euclidean visit-order heuristic, not an exact travelling-salesman solver
and not a galvo raster generator. All input rows are visited exactly once,
including duplicates. No closing edge back to the first point is added.

## Build

Requires CMake 3.24+, a C++17 compiler, MATLAB development headers/libraries,
and network access for the pinned header-only dependency. From the repo root:

```sh
cmake -S WayPoint/native/visitorder2d -B WayPoint/native/visitorder2d/build -DCMAKE_BUILD_TYPE=Release -DMatlab_ROOT_DIR=/Applications/MATLAB_R2025a.app
cmake --build WayPoint/native/visitorder2d/build --config Release --parallel
ctest --test-dir WayPoint/native/visitorder2d/build -C Release --output-on-failure
```

Use your MATLAB installation path on other machines. The MEX is placed in
`WayPoint/planning/private` and ignored by Git. Both Windows multi-config and
macOS single-config output locations are supported; Windows is not tested.
Set `WP_BUILD_MATLAB=OFF` for standalone core tests without MATLAB installed.
No Statistics and Machine Learning Toolbox is required.

## MATLAB API

```matlab
addpath('WayPoint/planning');
[orderedXY, order, info] = get2DHamiltonianPath(points);
[orderedXY, order, info] = get2DHamiltonianPath(points, [startX startY]);
% Disable local improvements for fastest nearest-unvisited route:
[orderedXY, order] = get2DHamiltonianPath(points, [], ImprovePasses=0);
% Reorder midpoint rectangles, retaining their widths and heights:
rects = plan.Tiles(t).RectanglesCenterWH_um{z};
[~, order] = get2DHamiltonianPath(rects(:,1:2));
orderedRects = rects(order,:);
```

Points are Nx2 full real finite single/double. Output coordinates preserve the
input class and values; `order` is an Nx1 double vector of one-based input row
indices. `startXY` only selects the first visit; it is not inserted into the
route. Without it, the first visit is leftmost, uppermost on ties. The first
visit is pinned during all local improvement passes. Equal-distance ties may
choose any matching original row.

## Performance and quality

- Compile-time dimension 2, specialized squared Euclidean metric, leaf size 16.
- In-process C++ MEX; no subprocess, text I/O, or NxN distance matrix.
- Exact nearest-unvisited KD-tree queries, filtering visited IDs within search.
- Rebuild after half the indexed points are consumed, geometrically shrinking
  the tree instead of accumulating tombstones until the end of the route.
- Duplicate-coordinate queries stop as soon as an unvisited zero-distance
  result is found.
- Default two bounded 2-opt passes, reversal window 32. Options `ImprovePasses`
  (0–5) and `Window` (0–128) bound the work independently of total point count.
  Each accepted reversal shortens the route; longer-range crossings may remain.
- O(N) storage. Expected nearest-neighbor scaling is roughly N log N for ordinary
  2D point distributions; KD-tree queries have no worst-case logarithmic bound.

`info.PathLength` excludes travel from startXY; `info.StartTravel` reports that
leg separately. `InitialPathLength` is the nearest-unvisited route length before
2-opt. `NativeTime_s` includes native preparation, tree builds, search and local
improvement, but excludes MATLAB validation/conversion. Units match the input.
Calling this for rectangle centers does not select scan-line directions or
optimize transitions between actual rectangle entry/exit points.

Tests independently compare greedy choices against brute force and check visit
permutations, starts, duplicate and collinear points, non-increasing route
length, and a 100,000-point run. MATLAB integration:

```matlab
addpath('WayPoint/tests'); test2DHamiltonianPath
```
