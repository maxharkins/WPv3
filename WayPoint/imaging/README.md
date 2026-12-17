# Mosaic imaging

Configure imaging in **ScanImage**, including channels, pixel settings, timing,
power and Z stack/range. In WayPoint click **Draw Mosaic**, draw the XY region
and choose tile overlap. **Grab Mosaic** runs one complete native ScanImage
GRAB at each XY tile. WayPoint applies its **Imaging zoom** setting and does
not rewrite ScanImage's Z, stack, Fast Z, power, channel or frame settings.
Changes made in ScanImage after drawing are used when grabbing.

Saving turns on automatically. TIFFs are named `mosaic-<timestamp>-<id>-tile-0001...`
and saved directly under:

```
C:\Users\SCIENTIFICA\Box\Zhang&Brown\Experiments\YYYY\YYYY-MM-DD_experiment-name\raw
```

The existing daily experiment folder is reused (including a renamed experiment).
The adjacent `log` folder holds a unique `*-manifest.mat`, checkpointed after each
saved tile. Failed/cancelled runs retain their saved TIFFs. Logging stays enabled,
and the output location, naming and WayPoint imaging zoom remain set after the run.

Each TIFF page retains ScanImage's native metadata and adds calibrated FOV, XY
position, native configured Z, tile index and provenance. Configured Z is not
presented as per-plane measured readback. Original frames/channels are preserved;
no blended/resampled stitched image replaces the raw tiles.

Images are plotted at their spatial positions **on the XY scene axes**. Each Z
plane previews the first saved channel/frame. Show mosaic and Show other depths
control visibility; otherwise the plane nearest View Z is shown. Scroll over the
XY axes to zoom in/out around the pointer. Drag empty XY space to pan; the
axes toolbar also provides Pan and Zoom tools. Incoming images and scene redraws do
not fit or reset the XY view limits.

Programmatic use (default automatic experiment location):

```matlab
plan = wpBuildMosaicPlan(hWP, [0 0 1000 500], 20);
run = wpExecuteMosaicPlan(hWP, plan);
```

An optional fourth argument overrides the raw output folder for scripts/tests.
Checks: `testMosaicSaving`, `testStageIntegration`, `testStageUI`.
