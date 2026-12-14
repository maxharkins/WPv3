# NanoVDB dependencies

The active Mac CPU backend is implemented and documented in `../README.md`.
It builds signed shell volumes with OpenVDB 14, converts them to NanoVDB,
extracts uniform spans, and writes merged rectangles through the shared writer.
`auto`, `cpu`, and the compatibility alias `nanocpu` select this backend.

`setup-windows.ps1` prepares the pinned NanoVDB CUDA dependency for the T400.
It does not build an implemented WayPoint CUDA adapter, nor does it install
the OpenVDB core required by the current CPU backend. For a Windows CPU build,
follow the parent README with OpenVDB/NanoVDB installed and available to CMake.

The future CUDA adapter must implement `VolumeBackend::rowRuns(y,z)` in
`../volume.hpp`, including the documented voxel-center and shell-parity rules.
It may cache batches internally. The rectangle merger, file writer, cleanup
ownership, and MATLAB functions are independent of that adapter.
