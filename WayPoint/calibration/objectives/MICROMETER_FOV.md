> Imported reference from main. This branch ports the calibration data and
> shared conversions. The Design Advanced Settings UI and ablation cutoff
> integration described below belong to main and are not included in this port.
> Profiles now live at objectives/objective-profiles.json; registration metadata
> lives at stage/imaging-geometry.json.

# Micrometer FOV calibration â€” 2026-11-24

For normal square imaging, `zoom2microns` returns both axis widths from the
selected objective: **20x/0.95 W: `820.10716804 / zoom` um**;
**10x/0.30: `1646.291267676838 / zoom` um**. `microns2zoom` is its exact inverse.
`wpImagingFOV` uses the same function for planning and image metadata.

The coefficient is the mean of `zoom * 2048 * distance_um / distance_px`
over these user measurements (2048 Ã— 2048 images):

| Zoom | Distance (Âµm) | Pixels |
|---:|---:|---:|
| 1 | 500 | 1250 |
| 1.3 | 400 | 1302 |
| 2 | 300 | 1496 |
| 4 | 150 | 1502 |
| 8 | 90 | 1790 |
| 16 | 40 | 1598 |

The model differs from each measured FOV by less than 0.5%. It assumes square
pixels; these measurements do not independently establish both axis scales.
At zoom 1.3 the model gives 630.851668 Âµm per axis.

`imaging-geometry.json` retains original overlap-registration diagnostics and
the old 777.170613 Âµm footprint used to identify and correct legacy captures.
Its FOV fields now match this model. Explicit imported image widths remain
unchanged. Existing saved metadata is not rewritten.

Objective selection is persisted in WayPoint/ObjectiveId and shared by imaging
and galvo conversions. Advanced Settings offers the two Olympus objectives.
Profiles live in objective-profiles.json. Both objectives are calibrated and
selectable in Design > Advanced Settings.
For an inverse-zoom fit, enter the measured full-field coefficient (um at zoom 1)
and update Source. A different equation requires updating both forward and inverse
conversions. Changing objectives clears the prepared Design plan and refreshes
the stage footprint. New manual capture metadata and Design plans record the
profile; historical image widths retain their capture scale. Beam diameter and
exposure settings require separate verification for each objective.


## 10x/0.30 calibration — 2026-12-06

The same mean-of-`zoom * FOV` method uses these 2048-pixel image widths:

| Zoom | Measured width (um) | Residual from fit |
|---:|---:|---:|
| 1 | 1645.20755164 | -0.0658% |
| 2 | 815.82587470 | -0.8892% |
| 10 | 165.00061745 | +0.2257% |
| 40 | 41.45748988 | +0.7294% |

Zooms 1, 2 and 10 use ruler image fits. Zoom 40 uses the user's **49.4 px/um**
measurement, superseding the automated broad-band estimate. Maximum residual
is 0.89%; this does not establish absolute accuracy or independently calibrate Y.

## Objective-specific ablation field cutoff

In Design > Advanced Settings, select the objective and set **Minimum ablation
zoom (this objective)**. The effective zoom is `max(requestedZoom, cutoff)` and
the usable centered square field is `Coefficient_um / effectiveZoom` per side.
For example, a 10x cutoff of 4 limits the field to 411.57 um per side; requested
zoom 10 still uses 164.63 um per side. A cutoff of 1 adds no restriction.

The cutoff is saved independently for each objective in WayPoint preferences.
The dialog previews effective zoom and field size. Imaging calibration and
imaging zoom remain independent of this ablation restriction. Design, mesh,
node and G-code ablation planning use the restricted field for tile sizing and
clipping. Design plans become stale when the objective or its cutoff changes;
legacy/imported paths outside the configured cutoff are rejected before motion
and must be rebuilt. The cutoff is a user-selected field-quality boundary,
not a correction or measurement of spherical aberration or field curvature.
