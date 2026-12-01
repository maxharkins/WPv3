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
    scene.addCircle([20 30],40,[125 125]);circle=wpBuildDesignContourPlan(scene,3,cfg);
    for ti=1:numel(circle.Tiles)
        for zi=1:numel(circle.Tiles(ti).Z)
            seg=circle.Tiles(ti).Segments{zi};xy=(seg(:,1:2)+seg(:,3:4))/2+circle.Tiles(ti).XY;
            assert(all(abs(vecnorm(xy-[20 30],2,2)-20)<.02),'Circle has interior fill strokes');
        end
    end
    scene.addPolygon([0 0;20 0;20 20;0 20;NaN NaN;5 5;5 15;15 15;15 5],[0 0],'Ring');
    ring=wpBuildDesignContourPlan(scene,4,cfg);assert(abs(ring.ExposedLength_um-120)<1e-8,'Hole contour lost');
    scene.addChannel([0 0 20],[100 0 20],20);channel=wpBuildDesignContourPlan(scene,5,cfg);assert(channel.BlankBetweenSegments);
    source=WPDesignScene;source.addPolygon([0 0;40 0;40 40;0 40],[0 10]);[v,f]=source.mesh(1);
    scene.addMesh(v,f,'Cube');meshPlan=wpBuildDesignContourPlan(scene,6,cfg);
    assert(abs(meshPlan.ExposedLength_um-480)<1e-7);checkSquare(meshPlan,40,40);
    % Every exposure receives exactly one contour segment, while blanked.
    blanked=false;calls=0;stopped=false;fail=false;xy=[];exposedLength=0;
    ops=struct('blank',@blank,'moveXY',@moveXY,'moveZ',@moveZ,'assertXY',@assertXY,'expose',@expose);
    record=wpExecuteChannelPlan(ring,ops,@()stopped,@progress);
    assert(strcmp(record.status,'completed')&&calls==ring.Strokes&&blanked);
    assert(abs(exposedLength-ring.ExposedLength_um)<1e-8,'Exposed travel crossed a gap or skipped the contour');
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
    assert(ring.Strokes==2,'Inner and outer boundaries must stay separate');
    [chain,~]=wpDesignContourStrokes([1 0 2 0;0 0 1 0;2 0 3 0],Inf);
    assert(numel(chain)==1&&size(chain{1},1)==4,'Open contour was split at an arbitrary start edge');
    app=StageTestApp;app.hSI=ChannelTestSI;app.Settings.Power_pct=10;appCleanup=onCleanup(@()delete(app));
    win=wpOpenDesignContourReview(app,scene,3,@runFake);winCleanup=onCleanup(@()deleteIfValid(win));
    scene.Objects{3}.Diameter=80;preview=getappdata(win,'Preview');preview();drawnow;
    reviewed=getappdata(win,'Plan');assert(reviewed.DesignObject.Diameter==40,'Review geometry was not frozen');
    start=findobj(win,'Tag','DesignStartAblation');assert(strcmp(start.Enable,'on'));
    stopped=false;start.ButtonPushedFcn(start,[]);drawnow;
    executed=getappdata(win,'Result');assert(strcmp(executed.status,'completed'));
    assert(~getappdata(win,'Running')&&strcmp(start.Enable,'on'),'Run cleanup failed');
    power=findobj(win,'Tag','ContourField_5');power.Value=5;power.ValueChangedFcn(power,[]);
    assert(strcmp(start.Enable,'off'),'Recipe changes did not invalidate the reviewed plan');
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
        assert(p.BlankBetweenSegments);r=wpExecuteChannelPlan(p,ops,cancelled,report);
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
