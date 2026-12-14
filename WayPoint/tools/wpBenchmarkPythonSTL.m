function report=wpBenchmarkPythonSTL(file,longest_um,xy_um,zstep_um)
% Geometry-only benchmark; no app, acquisition, motors, beams or PMTs.
    if nargin<2,longest_um=1200;end
    if nargin<3,xy_um=.5;end
    if nargin<4,zstep_um=2;end
    started=tic;
    vol=parseSTLFile(file);v=vol.xyz;
    v=v-(min(v,[],1)+max(v,[],1))/2;
    v=v*(longest_um/max(max(v,[],1)-min(v,[],1)));
    scene=WPDesignScene;id=scene.addMesh(v,vol.faces,'Python STL benchmark');scene.setMeshFill(id,true);
    importSeconds=toc(started);
    [fov,zoom]=wpAblationFOV(1.3);
    cfg=struct('ZStep_um',zstep_um,'BeamWaist_um',.8,'BeamOverlap',0,'XYResolution_um',xy_um, ...
        'ScanSpeed_mm_s',80,'Power_pct',0,'FOV_um',fov,'Zoom',zoom,'TileOverlap_um',10);
    plan=wpBuildDesignMeshPlan(scene,id,cfg);
    estimateStarted=tic;estimate=wpEstimateChannelTime(plan);estimateSeconds=toc(estimateStarted);
    report=plan.SlicerStatistics;report.ImportAndScale_s=importSeconds;
    report.Estimator_s=estimateSeconds;report.EstimatedWaveformGroups=estimate.WaveformGroups;
    report.TotalIncludingImport_s=toc(started);
    report.Dimensions_um=max(v,[],1)-min(v,[],1);
    report.XY_um=xy_um;report.ZStep_um=zstep_um;report.FOV_um=fov;
    report.Segments=plan.Segments;report.Strokes=plan.Strokes;
    fprintf('MATLAB/Python benchmark: %.2f s total including STL import; %.2f s worker round trip\n', ...
        report.TotalIncludingImport_s,report.RoundTrip_s);
    disp(report);
end
