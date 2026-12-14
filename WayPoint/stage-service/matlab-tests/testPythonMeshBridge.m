function testPythonMeshBridge()
% Real MATLAB -> Python -> MAT -> existing hardware-free plan consumer.
    v=[0 0 0;40 0 0;40 30 0;0 30 0;0 0 10;40 0 10;40 30 10;0 30 10];
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    scene=WPDesignScene;id=scene.addMesh(v,f,'Python bridge box');scene.setMeshFill(id,true);
    cfg=struct('ZStep_um',3,'BeamWaist_um',.8,'BeamOverlap',0,'XYResolution_um',2, ...
        'ScanSpeed_mm_s',80,'Power_pct',0,'FOV_um',60,'Zoom',4,'TileOverlap_um',5);
    plan=wpBuildPythonMeshPlan(scene,id,cfg);
    assert(numel(plan.Tiles)==1&&numel(plan.Tiles.Z)==5);
    assert(iscell(plan.Tiles.StrokePaths)&&iscell(plan.Tiles.StrokePaths{1}));
    assert(plan.Segments==75&&plan.Strokes==5);
    total=0;
    for z=1:5
        [paths,counts]=wpChannelLayerPaths(plan.Tiles,z,true);
        assert(numel(paths)==1&&counts==15);total=total+sum(counts);
        assert(size(paths{1},1)==30);
    end
    assert(total==plan.Segments);
    estimate=wpEstimateChannelTime(plan);assert(all(isfinite(estimate.AblationRange_s)));
    fprintf('PASS: real Python bridge, exact tile/cell structure, paths, counts and existing time estimator\n');
end
