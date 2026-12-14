function testDesignContours()
% Real plans and sequencer with fake operations. Never connects to hardware.
    cfg=struct('ZStep_um',5,'BeamWaist_um',2,'BeamOverlap',.5,'FOV_um',150, ...
        'Dwell_s',1e-5,'Power_pct',10,'Zoom',2,'AllowUnsyncedBeam',false);
    scene=WPDesignScene;scene.addPolygon([0 0;40 0;40 40;0 40],[125 125],'Square');
    plan=wpBuildDesignContourPlan(scene,1,cfg);
    assert(plan.BlankBetweenSegments&&plan.Segments==4&&abs(plan.ExposedLength_um-160)<1e-8);
    assert(isequal(plan.Tiles.Z,125));checkSquare(plan,40,40);
    scene.addPolygon([0 0;600 0;600 400;0 400],[100 110],'Large');
    large=wpBuildDesignContourPlan(scene,2,cfg);assert(numel(large.Tiles)>1);
    assert(abs(large.ExposedLength_um-3*2000)<1e-7,'Tiling duplicated or omitted contour length');checkSquare(large,600,400);
    overlapping=cfg;overlapping.TileOverlap_um=25;
    tiled=wpBuildDesignContourPlan(scene,2,overlapping);
    assert(abs(tiled.ExposedLength_um-large.ExposedLength_um)<1e-7,'Tile overlap changed exposure length');
    assert(all(abs(diff(unique(vertcat(tiled.Tiles.XY)*[1;0])))-115<1e-7));
    checkSquare(tiled,600,400);
    scene.addCircle([20 30],40,[125 125]);circle=wpBuildDesignContourPlan(scene,3,cfg);
    for ti=1:numel(circle.Tiles)
        for zi=1:numel(circle.Tiles(ti).Z)
            seg=circle.Tiles(ti).Segments{zi};xy=(seg(:,1:2)+seg(:,3:4))/2+circle.Tiles(ti).XY;
            assert(all(abs(vecnorm(xy-[20 30],2,2)-20)<.02),'Circle has interior fill strokes');
        end
    end
    scene.addPolygon([0 0;20 0;20 20;0 20;NaN NaN;5 5;5 15;15 15;15 5],[0 0],'Ring');
    ring=wpBuildDesignContourPlan(scene,4,cfg);assert(abs(ring.ExposedLength_um-120)<1e-8,'Hole contour lost');
    polygonScene=WPDesignScene;
    polygonScene.addPolygon(scene.Objects{4}.Polygon.Vertices,[0 10],'Filled ring');
    polygonScene.setPolygonFill(1,true);
    saved=polygonScene.snapshot();polygonScene.restore(saved);
    filledPolygon=wpBuildDesignContourPlan(polygonScene,1,cfg);
    tile=filledPolygon.Tiles;
    paths=tile.StrokePaths{1};
    assert(numel(paths)>1&&isequal(tile.StrokePaths{1},tile.StrokePaths{3}));
    assert(size(tile.Segments{1},1)==30);
    exposed=0;
    % Validate in the same local frame, admitting only boundary roundoff.
    filledRegion=polybuffer(translate(polygonScene.Objects{1}.Polygon,-tile.XY),2e-7);
    for i=1:numel(paths)
        path=paths{i};
        exposed=exposed+sum(vecnorm(diff(path),2,2));
        [~,outside]=intersect(filledRegion,path);
        assert(~any(vecnorm(diff(outside),2,2)>1e-8),'Raster crosses the polygon hole');
    end
    assert(abs(filledPolygon.ExposedLength_um-3*exposed)<1e-7);
    % At instrument coordinates, clipping a turn exactly along a slanted
    % edge can incorrectly classify it as outside because of roundoff.
    convexScene=WPDesignScene;
    vertices=[0 0;65 8;58 55;2 42];
    for x=[-14770 -14210]
        index=convexScene.addPolygon(vertices+[x -21892],[135 165]);
        convexScene.setPolygonFill(index,true);
    end
    convexCfg=cfg;convexCfg.ZStep_um=2.5;convexCfg.BeamWaist_um=.8;
    convexCfg.BeamOverlap=0;convexCfg.FOV_um=630.9;convexCfg.Dwell_s=.002;
    convexCfg.TileOverlap_um=15;
    convexBatch=wpBuildDesignScenePlan(convexScene,convexCfg);
    assert(numel(convexBatch.Tiles)==2&&convexBatch.Strokes==26);
    for t=1:2
        tile=convexBatch.Tiles(t);
        assert(isequal(tile.Z,165:-2.5:135));
        assert(all(cellfun(@isscalar,tile.StrokePaths)));
    end
    scene.addChannel([0 0 20],[100 0 20],20);channel=wpBuildDesignContourPlan(scene,5,cfg);assert(channel.BlankBetweenSegments);
    source=WPDesignScene;source.addPolygon([0 0;40 0;40 40;0 40],[0 10]);[v,f]=source.mesh(1);
    scene.addMesh(v,f,'Cube');meshPlan=wpBuildDesignContourPlan(scene,6,cfg);
    assert(abs(meshPlan.ExposedLength_um-480)<1e-7);checkSquare(meshPlan,40,40);
    % Each field/Z exposes one waveform, including fast beam-on connectors.
    blanked=false;calls=0;stopped=false;fail=false;xy=[];exposedLength=0;
    ops=struct('blank',@blank,'moveXY',@moveXY,'moveZ',@moveZ,'assertXY',@assertXY,'expose',@expose);
    record=wpExecuteChannelPlan(ring,ops,@()stopped,@progress);
    assert(strcmp(record.status,'completed')&&calls==ring.Strokes&&blanked);
    [joined,~,~,~,speeds]=wpChannelLayerPaths(ring.Tiles,1,true);
    assert(abs(exposedLength-sum(vecnorm(diff(joined{1}),2,2)))<1e-8);
    assert(any(speeds{1}==1000),'Separate contours need fast beam-on travel');
    calls=0;fail=true;
    expect(@()wpExecuteChannelPlan(ring,ops,@()false,@(~)[]),'Test:Exposure');assert(blanked);
    fail=false;stopped=true;calls=0;
    expect(@()wpExecuteChannelPlan(ring,ops,@()stopped,@(~)[]),'WPChannel:Cancelled');assert(calls==0&&blanked);
    % User's 600-um circle at 2 ms dwell is one continuous closed loop.
    realistic=cfg;realistic.FOV_um=777.2;realistic.BeamWaist_um=.8;
    realistic.BeamOverlap=0;realistic.Dwell_s=.002;
    bigCircle=WPDesignScene;bigCircle.addCircle([-10900 -30200],600,[125 125]);
    continuous=wpBuildDesignContourPlan(bigCircle,1,realistic);
    assert(continuous.Strokes==1&&numel(continuous.Tiles)==1,'Circle was chopped into separate scans');
    loop=continuous.Tiles.StrokePaths{1}{1};assert(norm(loop(1,:)-loop(end,:))<1e-7,'Circle loop is open');
    assert(size(loop,1)==97,'Expected one joined 96-edge loop');
    assert(ring.Strokes==1&&numel(ring.Tiles.StrokePaths{1})==2,'Both source boundaries must share one waveform');
    [chain,~]=wpDesignContourStrokes([1 0 2 0;0 0 1 0;2 0 3 0],Inf);
    assert(numel(chain)==1&&size(chain{1},1)==4,'Open contour was split at an arbitrary start edge');
    batchScene=WPDesignScene;
    batchScene.addPolygon([0 0;40 0;40 40;0 40],[0 20]);
    batchScene.addChannel([200 0 0],[300 0 0],20);
    batchCfg=cfg;batchCfg.TileOverlap_um=10;
    batch=wpBuildDesignScenePlan(batchScene,batchCfg);
    assert(numel(batch.DesignObjects)==2&&batch.BlankBetweenSegments);
    extrusion=batch.Tiles(1);
    assert(isequal(extrusion.Z,20:-5:0));
    assert(all(cellfun(@(p)isequal(p,extrusion.StrokePaths{1}),extrusion.StrokePaths)));
    [raster,rasterCounts]=wpChannelLayerPaths(batch.Tiles(2),1,true);
    assert(isequal(raster{1},wpChannelRasterPath(batch.Tiles(2).Segments{1})));
    assert(rasterCounts==size(batch.Tiles(2).Segments{1},1));
    calls=0;
    batchRecord=wpExecuteChannelPlan(batch,ops,@()false,@(~)[]);
    assert(calls==batch.Strokes&&batchRecord.completedSegments==batch.Segments&&blanked);
    app=StageTestApp;app.hSI=ChannelTestSI;app.Settings.Power_pct=10;appCleanup=onCleanup(@()delete(app));
    app.hSI.hRoiManager.scanZoomFactor=2;
    win=wpOpenDesignContourReview(app,scene,3,@runFake);winCleanup=onCleanup(@()deleteIfValid(win));
    scene.Objects{3}.Diameter=80;preview=getappdata(win,'Preview');preview();drawnow;
    reviewed=getappdata(win,'Plan');assert(reviewed.DesignObject.Diameter==40,'Review geometry was not frozen');
    assert(reviewed.Config.Zoom==1.3&&reviewed.Config.AllowUnsyncedBeam);
    assert(abs(reviewed.Config.FOV_um-zoom2microns(1.3))<1e-8);
    assert(app.hSI.hRoiManager.scanZoomFactor==2);
    oversized=reviewed;oversized.Config.FOV_um=zoom2microns(1);
    expect(@()wpRunChannelPlan(app,oversized,@()false,@(~)[]),'WPChannel:FOV');
    app.hSI.acqState='grab';
    expect(@()wpRunChannelPlan(app,reviewed,@()false,@(~)[]),'WPChannel:Busy');
    app.hSI.acqState='idle';
    start=findobj(win,'Tag','DesignStartAblation');assert(strcmp(start.Enable,'on'));
    stopped=false;start.ButtonPushedFcn(start,[]);drawnow;
    executed=getappdata(win,'Result');assert(strcmp(executed.status,'completed'));
    assert(~getappdata(win,'Running')&&strcmp(start.Enable,'on'),'Run cleanup failed');
    power=findobj(win,'Tag','ContourField_5');power.Value=5;power.ValueChangedFcn(power,[]);
    assert(strcmp(start.Enable,'off'),'Recipe changes did not invalidate the reviewed plan');
    workspace=wpOpenDesignWorkspace([]);workspaceCleanup=onCleanup(@()deleteIfValid(workspace));
    workspaceScene=getappdata(workspace,'Scene');workspaceScene.addCircle([0 0],40,[0 0]);
    workspaceScene.Objects{1}.Name='Linked overlap test';
    select=getappdata(workspace,'Select');select(1);
    reviewButton=findobj(workspace,'Text','Review…');reviewButton.ButtonPushedFcn(reviewButton,[]);
    linked=findall(groot,'Type','figure','Name',['Ablation | ' workspaceScene.Objects{1}.Name]);
    linkedCleanup=onCleanup(@()deleteIfValid(linked));
    designOverlap=findobj(workspace,'Tag','DesignMosaic_overlap');
    reviewOverlap=findobj(linked,'Tag','ContourField_7');
    designOverlap.Value=30;designOverlap.ValueChangedFcn(designOverlap,[]);
    assert(reviewOverlap.Value==30);
    linkedPreview=getappdata(linked,'Preview');linkedPreview();
    reviewOverlap.Value=35;reviewOverlap.ValueChangedFcn(reviewOverlap,[]);
    assert(designOverlap.Value==35&&~isappdata(linked,'Plan'));
    scene.addChannel([0 0 20],[1250 0 20],30);
    volume=wpOpenDesignContourReview(app,scene,numel(scene.Objects),@runFake,25);
    volumeCleanup=onCleanup(@()deleteIfValid(volume));
    volumePreview=getappdata(volume,'Preview');volumePreview();
    filled=getappdata(volume,'Plan');
    assert(filled.Config.Zoom==1.3&&app.hSI.hRoiManager.scanZoomFactor==2);
    assert(numel(filled.Tiles)==3&&filled.Config.TileOverlap_um==25);
    edges=zeros(numel(filled.Tiles),2);
    for t=1:numel(filled.Tiles)
        tile=filled.Tiles(t);
        s=tile.Segments{tile.Z==20};
        assert(all(s(:,2)==s(:,4))&&all(s(:,3)-s(:,1)>300));
        assert(all(abs(s(:))<=wpAblationFOV()/2-5));
        assert(all(diff(s(:,2))>0&diff(s(:,2))<=filled.Sampling_um+1e-8));
        edges(t,:)=[s(1,1) s(1,3)]+tile.XY(1);
    end
    assert(abs(edges(1,1))<1e-8&&abs(edges(end,2)-1250)<1e-8);
    assert(all(abs(edges(1:end-1,2)-edges(2:end,1))<1e-8));
    volumeStart=findobj(volume,'Tag','DesignStartAblation');volumeStart.ButtonPushedFcn(volumeStart,[]);
    volumeResult=getappdata(volume,'Result');
    assert(volumeResult.run.completedStrokes==filled.Strokes&&volumeResult.run.completedSegments==filled.Segments);
    disp('PASS: contour-only circles/polygons/meshes/channels, holes, single Z, tiling, blanked strokes, failure/cancel, review/start wiring');
    function blank(),blanked=true;end
    function moveXY(target),assert(blanked);xy=target;end
    function moveZ(~),assert(blanked);end
    function assertXY(target),assert(blanked&&isequal(xy,target));end
    function expose(path)
        assert(blanked&&size(path,2)==2&&size(path,1)>=2);blanked=false;calls=calls+1;
        exposedLength=exposedLength+sum(vecnorm(diff(path),2,2));
        if fail,error('Test:Exposure','Injected failure');end
    end
    function progress(~),assert(blanked,'Progress returned before beam blanking');end
    function result=runFake(~,p,cancelled,report)
        r=wpExecuteChannelPlan(p,ops,cancelled,report);
        result=struct('status',r.status,'run',r);
    end
end
function checkSquare(plan,w,h)
    for ti=1:numel(plan.Tiles)
        for zi=1:numel(plan.Tiles(ti).Z)
            seg=plan.Tiles(ti).Segments{zi};assert(all(abs(seg)<plan.Config.FOV_um/2,'all'));
            xy=(seg(:,1:2)+seg(:,3:4))/2+plan.Tiles(ti).XY;
            assert(all(min(abs([xy(:,1) xy(:,1)-w xy(:,2) xy(:,2)-h]),[],2)<1e-7),'Interior fill or exposed connector');
        end
    end
end
function expect(action,id)
    try,action();catch ME,assert(strcmp(ME.identifier,id),'Unexpected error: %s',ME.message);return;end
    error('Test:Expected','Expected %s',id);
end
function deleteIfValid(win),if isgraphics(win),delete(win);end,end
