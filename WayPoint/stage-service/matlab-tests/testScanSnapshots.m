function testScanSnapshots()
% Exercise real MAT/JSON persistence with geometry, recipes and playback data.
    folder=tempname;mkdir(folder);
    cleanup=onCleanup(@()rmdir(folder,'s')); %#ok<NASGU>
    scene=WPDesignScene;
    scene.addPolygon([0 0;10 0;10 10;0 10],[0 0],'Saved polygon');
    recipe=wpDesignScanRecipe(struct('ScanSpeed_mm_s',10));
    scene.setScanSettings(1,recipe);
    design=WPDesignController(scene);
    design.prepare(recipe,struct('Zoom',1.3,'DeepFirst',true,'BeamWaist',.8));
    plan=design.hScanPlan.Objects{1};
    stats=struct('Fs_Hz',20000,'DTI500nm_ms',.05,'traversalDuration_s',.004);
    waveform=struct('Vao',[0 1;2 3],'stats',stats,'channels',[0 1],'device','Dev1');
    snapshot=struct('Scene',scene.snapshot(),'Plan',plan,'DTI500nm_ms',.05, ...
        'AppSettings',struct('PockelsCalibration',struct('powerEfficiency',.2)), ...
        'CalibrationModel',struct('a1',1,'a3',0,'c2',0), ...
        'PreparedLayers',{{waveform}});
    files=wpSaveScanSnapshot(snapshot,'test-scan',folder);
    loaded=load(files.mat,'snapshot');
    assert(isequaln(loaded.snapshot.Plan,plan));
    assert(isequal(loaded.snapshot.PreparedLayers{1}.Vao,waveform.Vao));
    assert(loaded.snapshot.DTI500nm_ms==.05);
    assert(loaded.snapshot.AppSettings.PockelsCalibration.powerEfficiency==.2);
    restored=WPDesignScene;restored.restore(loaded.snapshot.Scene);
    restoredRecipe=restored.scanSettings(1,recipe);assert(restoredRecipe.ScanSpeed_mm_s==10);
    readable=jsondecode(fileread(files.json));
    assert(readable.Plan.Config.ScanSpeed_mm_s==10 && readable.DTI500nm_ms==.05);
    assert(strcmp(readable.Scene.Objects.Polygon.Type,'polyshape'));
    assert(isequal(readable.Scene.Objects.Polygon.Vertices_um,scene.Objects{1}.Polygon.Vertices));
    assert(readable.PreparedLayers.stats.Fs_Hz==20000);
    snapshot.PreparedLayers{1}.Vao=reshape(1:20000,[],2);
    second=wpSaveScanSnapshot(snapshot,'test-scan',folder);
    large=load(second.mat,'snapshot');
    assert(isequal(large.snapshot.PreparedLayers{1}.Vao,snapshot.PreparedLayers{1}.Vao));
    compact=jsondecode(fileread(second.json));
    assert(compact.PreparedLayers.Vao.Elements==20000);
    assert(isequal(compact.PreparedLayers.Vao.Size(:),[10000;2]));
    assert(~strcmp(files.mat,second.mat));
    failed=false;
    try,wpSaveScanSnapshot(snapshot,'test-scan',fullfile(folder,'missing'));
    catch ME,failed=strcmp(ME.identifier,'WPScan:SnapshotFolder');end
    assert(failed,'Missing metadata directory must prevent scan startup');
    fprintf('testScanSnapshots passed\n');
end
