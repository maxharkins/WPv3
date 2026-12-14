# WayPoint native STL mask slicer

C++17 command-line slicer for **filled binary masks**, with an OpenGL 4.1 GPU
backend and a portable double-precision CPU reference backend. The input STL's
coordinates are already in **microns**. This produces masks, not the contour
scan paths returned by `sliceTriangulationToScanPaths.m`.

## Build on macOS

Requires Xcode command-line tools and CMake. No third-party GPU dependencies on Mac.

```sh
cmake -S WayPoint/native/slicer -B build/slicer -DCMAKE_BUILD_TYPE=Release
cmake --build build/slicer --parallel
ctest --test-dir build/slicer --output-on-failure
```

## Build on Windows (PC)

Requires Visual Studio 2022 C++ tools, CMake, and OpenGL 4.1-capable vendor GPU
drivers. Install the GPU dependencies with [vcpkg](https://github.com/microsoft/vcpkg):

```powershell
vcpkg install glew:x64-windows glfw3:x64-windows
cmake -S WayPoint/native/slicer -B build/slicer -A x64 "-DCMAKE_TOOLCHAIN_FILE=$env:VCPKG_ROOT/scripts/buildsystems/vcpkg.cmake"
cmake --build build/slicer --config Release --parallel
ctest --test-dir build/slicer -C Release --output-on-failure
```

The executable is `build/slicer/Release/wpslicer.exe`. vcpkg's app-local deployment
normally places required DLLs beside it; retain those DLLs when moving the exe.
For a dependency-free CPU build on either OS, configure with `-DWP_ENABLE_GPU=OFF`.
The Windows build configuration is provided but has not been executed on this Mac.

## Run

```sh
build/slicer/wpslicer model.stl --xy 0.2 --z 0.5 --out model.wps
```

Windows equivalent:

```powershell
.\build\slicer\Release\wpslicer.exe model.stl --xy 0.2 --z 0.5 --out model.wps
```

Useful options:

- `--backend gpu`: require GPU; report failures instead of falling back.
- `--backend cpu`: use the CPU reference implementation.
- `--backend auto`: default; try GPU, then restart the output with CPU on failure.
- `--tile 4096`: maximum XY tile side in pixels. Tiles can exceed the overall
  texture-size limit because each is processed independently; each individual
  packed texture must still fit the device's limits.
- `--batch 64`: requested Z layers per batch. 128 is also supported when device
  limits and the working-buffer budget permit it.
- `--memory-mb 256`: target budget for one packed texture, two PBOs, and one CPU
  staging copy. Batch size is reduced to fit. Mesh data, candidate indices,
  driver allocations, output, and OS memory are additional costs.
- `--dry-run`: report dimensions, effective batch size, and untiled packed bytes.
  Use this before extremely fine jobs; output can still be enormous at 1 bit/pixel.

An existing output or `.partial` is preserved and causes an error. A successful
run renames its completed `.partial` file into place. Only one writer should use
a particular output path at a time. Progress is printed every 100 tile batches.

## Sampling and geometry rules

- Grid origin is the STL's minimum XYZ; original world coordinates are retained
  in the file header. No scaling, rotation, or recentering is applied.
- Grid dimensions are `ceil((max-min)/spacing)`.
- Pixel `(x,y)` on layer `z` samples `origin + ([x+.5,y+.5]*xy, (z+.5)*dz)`.
  A final padded sample can therefore lie beyond the mesh and be empty.
- Triangle/plane and scanline crossings use half-open intervals to count shared
  edges once. Boundary-coincident samples follow that parity rule.
- Meshes should be closed, watertight, and non-self-intersecting. STL normals and
  winding are not used. Even/odd fill supports cavities and disconnected solids;
  overlapping nested solids use XOR/parity semantics, not a boolean union.
  The parser checks format and finite vertices, **not mesh manifoldness**.
- CPU geometry uses doubles. GPU vertices are origin-rebased floats. GPU mode
  rejects extents above 2^20 sample spacings per axis; CPU mode remains available
  for finer grids. This policy limits floating-point error but does not eliminate
  CPU/GPU differences at samples arbitrarily close to a boundary. For precision-
  critical jobs, compare CPU results for representative slices.

## GPU implementation

1. Create a native offscreen CGL context on Mac, or an invisible GLFW context on
   Windows/Linux. No visible window is needed. Windows/Linux require a usable
   graphics session and drivers; CPU mode does not.
2. Upload all triangle vertices **once** into a texture buffer. This is a GPU
   geometry buffer rather than a conventional vertex-drawing VBO.
3. Sweep Z batches using sorted triangle Z bounds, then filter candidate triangle
   IDs by tile Y and the +X parity-ray domain. Only index lists are updated.
   Triangles strictly to the right of a tile cannot be discarded: their parity
   crossings determine whether its pixels are inside the solid.
4. Draw one instanced fullscreen triangle per slice in **one draw call per
   batch**. A geometry shader assigns `gl_Layer` into an FBO-backed
   `GL_TEXTURE_2D_ARRAY`.
5. Each fragment computes a complete **32-pixel word**, XORing half-open mesh
   cross-section crossings. The target is `GL_R32UI`; there is no intermediate
   grayscale volume or separate packing pass.
6. Transfer the entire packed array using one `glGetTexImage` into a PBO.
   Two PBOs and fences allow rendering/transfers to queue before CPU consumption.
   This overlaps work when the driver/hardware can do so; it cannot guarantee
   asynchronous execution or remove disk bandwidth costs.

This is a correctness-tested implementation, not a measured speed claim. The
fragment workload still scales with candidate triangles times packed pixels;
large dense meshes can need a BVH or finer spatial acceleration. This is not a
triangle-rasterization/stencil slicer and should be benchmarked on your meshes.

## Read from MATLAB

Add `WayPoint/geometry/slicing` to the MATLAB path:

```matlab
header = readPackedSliceMasks('model.wps'); % metadata only
readPackedSliceMasks('model.wps', @consumeTile);

function consumeTile(tile, words)
    % words: uint32 [ceil(tileWidth/32), tileHeight, layerCount]
    % tile.OriginPixel: zero-based [x y z]; tile.Size: [width height layers].
    % For local pixel x (zero-based), row y, layer z:
    x = 0; y = 1; z = 1;
    occupied = bitget(words(floor(x/32)+1, y, z), mod(x,32)+1);
end
```

The importer/app callbacks are not changed to run this automatically. The reader
streams one tile batch at a time and does not allocate the full volume.

## File format (`.wps`, version 1)

All numbers are little-endian. Rows increase in +Y; layers increase in +Z.

| Header field | Encoding |
| --- | --- |
| Magic | 8 bytes `WPSMASK1` |
| Version, reserved flags | 2 × uint32 (`1`, `0`) |
| NX, NY, NZ, tile side, effective batch size | 5 × uint64 |
| Origin X, Y, Z, XY spacing, Z spacing (µm) | 5 × float64 |

Repeated records run to EOF:

| Record field | Encoding |
| --- | --- |
| X, Y, Z starting indices (zero-based) | 3 × uint64 |
| Width, height, layer count | 3 × uint64 |
| Words per row | uint64, `ceil(width/32)` |
| Payload | uint32 `[layer][row][word]`, X varying fastest |

Bit 0 is the lowest X in a word. Unused high bits of a tile's last word are zero.
Record order is Z batch, tile Y, tile X. The last tile or batch may be smaller.
Tile boundaries need not align with global 32-pixel words; use each record's X.
Per-record headers and per-tile word padding add to the untiled size estimate.

## Verification

The default CTest suite checks analytic cubes, cavities, sloped tetrahedra,
negative/translated coordinates, partial words, tile coverage, batch boundaries,
binary STL headers beginning with `solid`, ASCII STL, malformed input, and output
preservation. Fixtures are generated in temporary directories.

To also require GPU/CPU agreement for the CLI fixtures:

```sh
cmake -S WayPoint/native/slicer -B build/slicer -DWP_TEST_GPU=ON
cmake --build build/slicer --config Release --parallel
ctest --test-dir build/slicer -C Release --output-on-failure
```
