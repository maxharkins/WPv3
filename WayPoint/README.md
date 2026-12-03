# WayPoint

MATLAB control and planning for stage-tiled imaging and laser ablation.
The App Designer entry point is `app/WP.mlapp`.

## Source layout

| Folder | Purpose |
| --- | --- |
| `app/` | App Designer UI and runtime helpers |
| `geometry/` | Import, transforms, slicing, and export |
| `planning/` | Stage coverage, scan paths, and design plans |
| `scanning/` | Acquisition and beam-path playback |
| `imaging/`, `mosaics/` | Image acquisition, metadata, and mosaic assembly |
| `movement/`, `stage-service/` | MATLAB motor integration and standalone XY service |
| `calibration/` | Calibration functions, measured configuration, and procedures |
| `models/`, `plotting/`, `logging/` | Data models, visualization, and run records |
| `stage-service/matlab-tests/` | Regression tests and fake devices |
| `tools/`, `userscripts/` | Maintenance utilities and operator workflows |
| `designs/` | Editable design examples and fixture generators |

Existing directory names are retained for MATLAB path compatibility. Local
`build/` captures, logs, crash dumps, generated design previews, and Python
caches are ignored. Ignoring these files does not remove them from disk.
STL/TIFF and other acquisition exports remain covered by the root ignore rules.

## ScanImage machine data file (MDF)

The instrument MDF is [MP2000_2023.m](file:///C:/Users/SCIENTIFICA/Documents/MATLAB/MDFs/MP2000%20Premium%20ScanImage/MP2000_2023.m),
located at `C:\Users\SCIENTIFICA\Documents\MATLAB\MDFs\MP2000 Premium ScanImage\MP2000_2023.m`.

An [archived reference copy](reference/mdf/MP2000_2023.m.txt) was captured on
2026-12-03. It is for reference only and is not used by WayPoint or ScanImage.
The `.m.txt` extension keeps the snapshot from being treated as a MATLAB script.
Use the original instrument MDF for configuration; the snapshot is not kept in sync.

## Offline validation

From this folder, in a separate MATLAB process:

```matlab
addpath('tools');
wpRunOfflineRegression;
```

The runner explicitly adds source/test folders, uses fake devices and synthetic
data, and excludes instrument startup scripts and TCP/simulator tests. It
creates local test output under ignored build directories. Do not run the
instrument-specific maintenance or calibration scripts as part of this suite.

Simulator-dependent service tests and build instructions are described in
[stage-service/README.md](stage-service/README.md).

## Workflows

- [Acquisition computer troubleshooting: browser startup and high disk usage](reference/COMPUTER_TROUBLESHOOTING.md)
- [Design workspace and contour planning](planning/DESIGN_WORKSPACE.md)
- [Adaptive STL stage coverage and overlap exposure](planning/ADAPTIVE_STAGE_COVERAGE.md)
- [Resume interrupted line scans](scanning/SCAN_RECOVERY.md)
- [Micrometer FOV calibration](calibration/MICROMETER_FOV.md)
- [Stage/image calibration](calibration/STAGE_IMAGE_CALIBRATION.md)
- [Z actuator integration](movement/zfast/README.md)

The imaging calibration JSON describes this microscope's measured geometry;
its capture path records provenance and does not ship the raw acquisition.
