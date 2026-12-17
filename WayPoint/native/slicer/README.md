# WayPoint NanoVDB rectangle slicer

The default `auto` and `cpu` backends build a sparse signed volume on the CPU
with OpenVDB, convert it to NanoVDB, traverse uniform X spans, and merge identical
filled row runs across adjacent Y rows. No full binary mask is allocated or
written. Mesh conversion is CPU-based on the Mac. The old OpenGL and dense-mask implementations have been removed.

## Build on Mac

Requires CMake, Xcode command-line tools, and OpenVDB/NanoVDB headers (tested with
Homebrew OpenVDB 14.0.0):

```sh
brew install openvdb
cmake -S WayPoint/native/slicer -B WayPoint/native/slicer/build -DCMAKE_BUILD_TYPE=Release
cmake --build WayPoint/native/slicer/build --parallel
ctest --test-dir WayPoint/native/slicer/build --output-on-failure
```

## MATLAB

The existing function signature is unchanged:

```matlab
sliceSTLVolume(stlPath, outPath, resXY_um, resZ_um)
[slices, cleanup] = slice3DObject(object);
header = readSliceRectangles(slices.FilePath);
readSliceRectangles(slices.FilePath, @consumeLayer);

function consumeLayer(layer, rectangles)
    % rectangles: Nx4 uint64 [x_start y_start width height], zero-based pixels.
    % layer.Index: zero-based Z index. layer.Z_um: physical sampling Z.
end
```

Keep the cleanup handle alive, or register it with the scene. `slice3DObject`
creates `rectangles.wpr` and returns its metadata. Old `.wps` mask files are still
read with `readPackedSliceMasks`; the new rectangle format is intentionally
separate. The Slice button is not wired by this backend change.

## Command line

```sh
WayPoint/native/slicer/build/wpslicer model.stl --xy 1 --z 1 --backend auto --out slices.wpr
```

Coordinates and spacings are microns. Grid dimensions are `ceil(extent/spacing)`;
sample centers are `origin + ([x+.5,y+.5]*xy,(z+.5)*dz)`. The stored origin is the
mesh's original minimum XYZ. Rectangles are grid-cell regions, not contour
polygons. Physical rectangle centers are:

```
centerX = originX + (x_start + width/2) * xy
centerY = originY + (y_start + height/2) * xy
width_um = width * xy; height_um = height * xy
```

Existing output/partial files are preserved and rejected. Writes use a temporary
`.partial` file renamed only on success. The obsolete `--tile`, `--batch`, and `--memory-mb` options are rejected.
Conversion memory depends on boundary complexity. `--dry-run` reports grid dimensions only.

## Backend contract and Windows

`volume.hpp` defines `VolumeBackend::rowRuns(y,z)`: return sorted, disjoint,
half-open integer X intervals for that row, following the same sampling and
inside/outside rules. `rectangles.cpp` owns merging and `main.cpp` owns output.
`backend.cpp` owns selection. A future CUDA implementation belongs behind
`createNanoCUDA`; it can batch GPU rows internally. Neither MATLAB nor the
rectangle writer needs to change. `--backend gpu` currently returns an explicit
unsupported-backend error; it never silently runs the old OpenGL slicer.

On Windows, build the same CPU pipeline with an OpenVDB/NanoVDB installation
and Visual Studio C++ tools:

```powershell
cmake -S WayPoint/native/slicer -B WayPoint/native/slicer/build -A x64 "-DCMAKE_PREFIX_PATH=C:/path/to/openvdb/install"
cmake --build WayPoint/native/slicer/build --config Release --parallel
ctest --test-dir WayPoint/native/slicer/build -C Release --output-on-failure
```

Copy required OpenVDB/TBB DLLs alongside the executable or provide them on PATH.
For a workspace-local vcpkg installation and CPU-only NanoVDB dependencies,
after installing Visual Studio 2022 Build Tools with the C++ workload:

```powershell
git clone --depth 1 https://github.com/microsoft/vcpkg.git WayPoint/build/private/vcpkg
WayPoint/build/private/vcpkg/bootstrap-vcpkg.bat -disableMetrics
WayPoint/native/slicer/build-windows-cpu.ps1 -PythonExecutable C:/path/to/python.exe
```

The script disables CUDA in a local vcpkg overlay, builds the Release executable,
copies its runtime DLLs alongside it, and runs CTest. Supply Python to include
the CLI occupancy tests. MATLAB finds `build/Release/wpslicer.exe` automatically.
Dependencies live under `build/private` so MATLAB's `genpath` skips them.
The separate NanoVDB CUDA dependency script is preparation only; it does not
supply the OpenVDB core needed by this CPU build or implement the CUDA backend.
The Windows CPU build was verified with Visual Studio 2022, OpenVDB/NanoVDB
12.0.1, all three CTest groups, and MATLAB R2024a (`testNativeSlicer`).

## Geometry and limits

Closed mesh shells are connected by exactly matching vertex coordinates. Each
shell is converted separately and their inside signs are combined by XOR to
preserve cavities and overlapping-shell parity semantics. Touching shells,
non-manifold meshes, and cracks require mesh repair; there is no automatic
manifold validator. Conversion uses float coordinates in sampling-index space
and a narrow-band signed level set. Results close to the surface may differ
from exact triangle-ray tests, and subvoxel features can disappear. XY and Z
spacing may differ; only occupancy is used, not physical SDF distances.

The extractor skips uniform NanoVDB tiles using tree dimensions; leaf regions
are sampled individually. Y rows and Z layers are still traversed, and highly
fragmented geometry can produce many rectangles. This is not a guarantee that
all very fine volumes fit memory or complete quickly.

## Rectangle file format

Little-endian, version 1:

- 8-byte magic `WPSRECT1`; uint32 version=1, uint32 flags=0.
- uint64 NX, NY, NZ.
- float64 origin X/Y/Z, XY spacing, Z spacing (microns).
- For each layer in increasing Z: uint64 layer index, uint64 rectangle count,
  then count records of four uint64 values: X start, Y start, width, height.
- Starts are zero-based; extents are positive. Empty layers have count zero.
- No FOV/overlap is baked into this format. Those are later clipping operations.

CTest checks analytic occupancy, cavities, tetrahedra away from boundary ties,
ASCII/binary STL, rectangle coverage/nonoverlap, solid-layer merging, resolution
consistency, and overwrite protection. The MATLAB end-to-end check was run
against the built executable and validated streaming and temporary cleanup.
