function testChannelMosaic(port)
% Simulated XY + fake ScanImage writing real small TIFFs in the build folder.
    if nargin<1,port=49311;end
    app=StageTestApp();guard=onCleanup(@()delete(app));app.hSI=ChannelTestSI();
    wpInitializeStageClient(app,port);client=wpGetStageClient(app);
    deadline=tic;while ~client.isFresh()&&toc(deadline)<8,client.serviceTick('maintenance');pause(.05);end
    assert(strcmp(client.Latest.config.serial,'SIMULATOR'),'Refusing real hardware in this test');
    p=client.Latest.reported_xy_um(:).';
    cfg=struct('Diameter_um',10,'BeamWaist_um',2,'ZStep_um',2,'FOV_um',150, ...
        'Dwell_s',1e-5,'Power_pct',10,'TileOverlap',.1,'BeamOverlap',.5, ...
        'ImagingZoom',1.3,'ImagingPower_pct',7,'ImagingZStep_um',5,'ImagingFullZ',true, ...
        'RunId',char(datetime('now','Format','HHmmssSSS')));
    app.hSI.hStackManager.framesPerSlice=2;
    plan=wpBuildChannelPlan([p 10],[p+[1600 20] 15],cfg);
    root=fullfile(pwd,'stage-service','build',['mosaic-test-' cfg.RunId]);
    before=wpRunChannelMosaic(app,plan,'before',@()false,@(~)[],false,root);
    after=wpRunChannelMosaic(app,plan,'after',@()false,@(~)[],false,root);
    assert(strcmp(before.status,'completed')&&strcmp(after.status,'completed'));
    assert(app.hSI.GrabCalls==2,'Mosaic should use one native GRAB per phase, not per plane/tile');
    assert(numel(before.captures)==size(before.plan.XY,1)&&numel(before.nativeRuns)==1);
    assert(app.hSI.hRoiManager.scanZoomFactor==2&&app.hSI.hStackManager.enable&&app.hSI.hFastZ.enable);
    assert(~app.hSI.hChannels.loggingEnable&&strcmp(app.hSI.hScan2D.logFileStem,'original'));
    captures=[before.captures after.captures];
    for k=1:numel(captures)
        out=captures{k};md=out.metadata;
        expected=before.plan.XY(md.tile_index,:);
        assert(md.zoom_factor==1.3&&all(isfinite(md.xyz_um))&&all(abs(md.xyz_um(1:2)-expected)<=2));
        info=imfinfo(out.files{1});assert(contains(info(1).ImageDescription,'NativeScanImageZoom=1.3'));
        assert(contains(info(1).ImageDescription,'CustomMetadataJSON:'));
        index=out.pageIndex;
        assert(size(index,1)==numel(before.plan.Z{1})*2);
        assert(all(index(:,1)==md.tile_index),'TIFF pages assigned to wrong XY volume');
        for page=1:size(index,1)
            description=info(index(page,4)).ImageDescription;
            token=regexp(description,'CustomMetadataJSON:(.*)','tokens','once');pageMeta=jsondecode(token{1});
            assert(pageMeta.tile_index==md.tile_index&&pageMeta.z_index==index(page,2));
            assert(abs(pageMeta.z_um-before.plan.Z{md.tile_index}(pageMeta.z_index))<.01);
            assert(all(abs(pageMeta.xyz_um(1:2).'-expected)<=2));
        end
    end
    % Regression: tilted center-depth imaging previously split into one GRAB
    % per XY because each tile had a different single Z position.
    centerPlan=plan;centerPlan.Config.ImagingFullZ=false;
    grabCount=app.hSI.GrabCalls;
    center=wpRunChannelMosaic(app,centerPlan,'center',@()false,@(~)[],false,root);
    assert(app.hSI.GrabCalls==grabCount+1,'Tilted center-depth mosaic restarted GRAB at XY boundaries');
    assert(numel(center.nativeRuns)==1&&numel(center.captures)==size(center.plan.XY,1));
    assert(numel(center.plan.Z{1})==2&&isequal(center.plan.Z{1},[15 10]));
    assert(all(cellfun(@(z)isequal(z,center.plan.Z{1}),center.plan.Z)));
    for tile=1:numel(center.captures)
        assert(size(center.captures{tile}.pageIndex,1)==4);
        assert(all(center.captures{tile}.pageIndex(:,1)==tile));
    end
    % Standalone Designer mosaics share the same single-GRAB engine.
    designPlan=wpBuildDesignMosaicPlan([p p+[800 400]],[10 10],1.3,.1,7,5);
    designPlan.Config.PreserveZ=true;zMoveCount=app.hSI.hMotors.MoveCalls;
    grabCount=app.hSI.GrabCalls;
    design=wpRunChannelMosaic(app,designPlan,'capture',@()false,@(~)[],false,root);
    assert(app.hSI.GrabCalls==grabCount+1&&numel(design.captures)>1);
    assert(app.hSI.hMotors.MoveCalls==zMoveCount,'Fixed-plane mosaic commanded Z motion');
    for tile=1:numel(design.captures)
        assert(startsWith(design.captures{tile}.fileStem,'design-mosaic-'));
        assert(wpDesignAcceptCapture(app,design.captures{tile},'design-mosaic')==1);
    end
    editor=wpOpenDesignWorkspace(app);editorGuard=onCleanup(@()delete(editor));
    marker=findobj(editor,'Tag','DesignStageMarker');assert(all(isfinite([marker.XData marker.YData])));
    assert(~wpStageDisplayPaused(app));
    setappdata(app.UIFigure,'WPStageScanActive',true);
    assert(wpStageDisplayPaused(app),'Stage display must pause during a WP scan');
    setappdata(app.UIFigure,'WPStageScanActive',false);
    app.hSI.acqState='grab';
    assert(wpStageDisplayPaused(app),'Stage display must pause during ScanImage acquisition');
    app.hSI.acqState='idle';assert(~wpStageDisplayPaused(app));
    setRegion=getappdata(editor,'SetMosaicRegion');setRegion([p-[500 500] p+[1200 900]]);
    fit=findobj(editor,'Text','Fit');
    if isa(fit,'matlab.ui.container.Menu'),fit.MenuSelectedFcn(fit,[]);else,fit.ButtonPushedFcn(fit,[]);end
    exportapp(editor,fullfile(pwd,'build','design-mosaic-stage-preview.png'));
    settings=getappdata(app.UIFigure,'WPDesignMosaicSettings');assert(isequal(settings.Region,[p-[500 500] p+[1200 900]]));
    clear editorGuard;
    app.hSI.Fail=true;
    try wpRunChannelMosaic(app,plan,'failed',@()false,@(~)[],false,root);error('Test:Missing','No failure');
    catch ME,assert(strcmp(ME.identifier,'Test:Grab'));end
    assert(app.hSI.hRoiManager.scanZoomFactor==2&&~getappdata(app.UIFigure,'WPStageScanActive'));
    assert(app.hSI.hScan2D.hBeams{1}.powerFraction==0);
    assert(isequal(wpParseStageTarget('X=-11110',[1 2]),[-11110 2]));
    assert(isequal(wpParseStageTarget('Y -8839',[1 2]),[1 -8839]));
    assert(isequal(wpParseStageTarget('X 8356 Y -8839 um | idle',[1 2]),[8356 -8839]));
    assert(isequal(wpParseStageTarget('(1,2)',[9 9]),[1 2]));
    completed=client.CompletionCount;
    receive=timerfindall('Name','WP stage receive');maintenance=timerfindall('Name','WP stage connection');
    stop(receive);stop(maintenance);pause(1.2);
    assert(client.isFresh(),'Native receiver stopped when MATLAB timers stopped');
    client.waitForFresh(5,@()false);assert(client.isFresh()&&client.CompletionCount==completed,'Telemetry recovery replayed motion');
    start(receive);start(maintenance);
    phases={};failAt='';workflow=struct('ImageBefore',true,'ImageAfter',true);
    wpExecuteChannelWorkflow(workflow,@phase,@()false);
    assert(isequal(phases,{'before','ablation','after'}));
    phases={};failAt='before';
    try wpExecuteChannelWorkflow(workflow,@phase,@()false);error('Test:Missing','Expected before failure');
    catch ME,assert(strcmp(ME.identifier,'Test:Phase'));end
    assert(isequal(phases,{'before'}),'Failed before imaging advanced to ablation');
    wpUpdateChannelMosaicPreview(app,before.captures{1},'before');
    wpUpdateChannelMosaicPreview(app,after.captures{1},'after');
    preview=getappdata(app.UIFigure,'WPChannelMosaicPreview');state=getappdata(preview,'State');assert(state.images.Count==2);
    wpClearChannelMosaicPreview([],[],preview);state=getappdata(preview,'State');assert(state.images.Count==0);delete(preview);
    fprintf('PASS: before/after TIFFs, actual XYZ/zoom metadata, native metadata preserved, settings restored on success/fault, individual-axis input\n');
    function phase(name)
        phases{end+1}=name;
        if strcmp(name,failAt),error('Test:Phase','Simulated failed phase');end
    end
end
