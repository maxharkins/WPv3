# WayPoint calibration

Shared entry points `zoom2microns`, `microns2zoom`, `micronsToDegrees` and
`wpObjectiveProfile` stay here. `objectives` holds optical profiles, measurement
tables and source exports; `pockels` holds power calibration code; `stage` holds
stage-to-image analysis and registration provenance.

From the repository root, use `addpath(genpath(fullfile(pwd,'WayPoint')))` as in
the normal environment setup. App initialization also adds the calibration,
pockels and stage directories for existing nonrecursive path configurations.

The profile loader resolves objectives/objective-profiles.json relative to its
own file, independently of the working directory. Objective selection uses
main's `WayPoint/ObjectiveId` MATLAB preference (20x by default). To select 10x
before planning: `setpref('WayPoint','ObjectiveId','olympus-10x-030')`. Rebuild
existing plans after changing objectives. This port does not add main's Design
workspace UI or its ablation cutoff behavior to this refactored branch.

Pockels calibration runs continue to use the daily experiment calibration
folder, with the existing working-directory fallback; moving source code does
not relocate historical runs. No daily run artifacts are checked in here.

See objectives/MICROMETER_FOV.md for the source protocol and each objective's
README.md for measurement provenance and missing original images.
