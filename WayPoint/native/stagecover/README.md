# Native FOV covering

Used by `getStageCoverage` / `getStagePlan` for scanning, independently of the
OpenVDB slicer. See [planning documentation](../../planning/README.md) for the
geometry contract and build commands.

`wpstagecover input output` reads whitespace-separated text:

- usable core side, local-search seconds, rectangle count;
- one `[xmin ymin xmax ymax]` rectangle per row, in microns.

It outputs a header containing selected field count, candidate count, occupied
bin count, and total native seconds, followed by selected center XY rows.
Output is read only after a successful exit. MATLAB owns and removes the
per-call temporary directory.

The build downloads SetCoveringSolver at
`76c3395762acf685ae4fc17134b0164338303300` and OptimizationTools at
`cf0e77052f300ca90eb533d59526955e6f8c8858`. Their source and licenses are
preserved in `build/_deps`; SetCoveringSolver is MIT licensed. Only the greedy,
row-weighting local search, and supporting sources are compiled. Optional
MILP, coloring, and benchmark dependencies are not needed. No commercial solver
or MATLAB toolbox is required. The build directory is ignored by Git.

The native test independently subtracts selected core boxes from the original
continuous rectangles, covering random geometry, negative coordinates,
duplicated layers, thin strips, sparse clusters, and exact bin boundaries.
The MATLAB regression also checks clipping, overlap ownership, and mosaics.
