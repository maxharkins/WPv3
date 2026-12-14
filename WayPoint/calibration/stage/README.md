# Stage-to-image calibration

The analysis, waypoint generation and feature-tracking helpers are imported
from main. STAGE_IMAGE_CALIBRATION.md preserves its protocol for reference.
The acquisition entry point `calibrateStageImage` and stage-service hardware
integration are not ported into this branch; the acquisition commands in that
reference document require main. No new stage correction is applied.

imaging-geometry.json preserves historical overlap-registration diagnostics
for the 20x optical configuration; it is not the active objective profile or
a measured mechanical stage correction. Original stage acquisition frames
were not available in the source repository.
