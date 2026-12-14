from pathlib import Path
for file in ['planning/prepSequence.m','planning/wpBuildMeshScanPaths.m','models/Stacks.m']:
 p=Path(file);s=p.read_text().replace('wpAblationFOV(app.Settings.ZoomFactor)','wpAblationFOV(microns2zoom(min(app.Settings.FOVSize_um)))');p.write_text(s)
