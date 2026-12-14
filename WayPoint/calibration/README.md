# Calibration

- `objectives/`: current optical profiles, zoom/galvo conversions and lens measurements.
- `pockels/`: power calibration and its app action.
- `stage/`: stage-to-image analysis helpers.

From the repository root: `addpath(genpath(fullfile(pwd,'WayPoint','calibration')))`.
App initialization adds all three code folders.

Objective selection is persisted in `WayPoint/ObjectiveId` (20x by default).
To select 10x before planning: `setpref('WayPoint','ObjectiveId','olympus-10x-030')`.
Rebuild prepared paths after changing objectives.
