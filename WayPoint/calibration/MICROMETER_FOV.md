# Micrometer FOV calibration — 2026-11-24

For normal square imaging, `zoom2microns` returns both axis widths as
`820.10716804 / zoom` micrometers. `microns2zoom` is its exact inverse.
`wpImagingFOV` uses the same function for planning and image metadata.

The coefficient is the mean of `zoom * 2048 * distance_um / distance_px`
over these user measurements (2048 × 2048 images):

| Zoom | Distance (µm) | Pixels |
|---:|---:|---:|
| 1 | 500 | 1250 |
| 1.3 | 400 | 1302 |
| 2 | 300 | 1496 |
| 4 | 150 | 1502 |
| 8 | 90 | 1790 |
| 16 | 40 | 1598 |

The model differs from each measured FOV by less than 0.5%. It assumes square
pixels; these measurements do not independently establish both axis scales.
At zoom 1.3 the model gives 630.851668 µm per axis.

`imaging-geometry.json` retains original overlap-registration diagnostics and
the old 777.170613 µm footprint used to identify and correct legacy captures.
Its FOV fields now match this model. Explicit imported image widths remain
unchanged. Existing saved metadata is not rewritten.
