function testStageUI(port)
% Load the actual App Designer archive with a fake ScanImage Z backend.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    hSI=struct('hMotors',StageIntegrationTestMotor()); hSICtl=struct();
    assignin('base','hSI',hSI); assignin('base','hSICtl',hSICtl);
    app=WP(); cleanup=onCleanup(@()delete(app));
    app.UIFigure.Visible='off';
    assert(isprop(app,'Stage') && ~isprop(app,'hStage'));
    assert(isa(app.Stage,'VirtualStage'));
    assert(all(isnan(app.Stage.Position)) && ~app.Stage.IsReady);
    assert(strcmp(app.StartScanButton.Enable,'off'));
    assert(contains(app.StartScanButton.Tooltip,'click Slice'));
    controller=getappdata(app.UIFigure,'WPStageController');
    if nargin>0
        app.Config.Stage=struct('Port',port,'Token','waypoint-local-simulator-token');
    end
    controller.open();
    assert(~isempty(findall(groot,'Type','figure','Name','WayPoint stage')));
    setappdata(app.UIFigure,'WPScanRunning',true); controller.update();
    assert(strcmp(app.StartScanButton.Enable,'off') && strcmp(app.SliceButton.Enable,'off'));
    assert(contains(app.StartScanButton.Tooltip,'already running'));
    setappdata(app.UIFigure,'WPScanRunning',false);
    if nargin>0
        panel=findall(groot,'Type','figure','Name','WayPoint stage');
        click('Connect'); waitUntil(@()app.Stage.IsReady,8);
        % Keep repeated simulator runs independent of the preceding run's XY.
        resetID=moveStage(app,[0 0]); wpWaitForStageMove(app,resetID);
        before=app.Stage.Position;
        click('X +'); waitUntil(@()norm(app.Stage.Position-(before+[5 0]))<0.1 && app.Stage.IsReady,4);
        before=app.Stage.Position;
        click('Z + (SI)');
        assert(hSI.hMotors.samplePosition(3)==5 && isequal(app.Stage.Position,before));
        % Use the real native slicer/planner through the actual Slice callback.
        app.Config.ObjectiveId='olympus-20x-095w';
        source=WPScene.createObject('image','integration image');
        source.Data=logical([1 0 1;1 0 1]); source.FOV=[30 20];
        source.XYZ=[app.Stage.UserPosition+[10 10] 6];
        app.hScene=WPScene(source); refreshObjectList(app,1);
        callback=app.SliceButton.ButtonPushedFcn; callback(app.SliceButton,[]);
        assert(isstruct(app.hScanPlan) && wpScanPlanMatchesSelection(app));
        controller.update(); assert(strcmp(app.StartScanButton.Enable,'on'));
        other=source; other.ID=char(java.util.UUID.randomUUID()); other.Name='other image';
        app.hScene.addObjects(other); refreshObjectList(app,2); controller.update();
        assert(strcmp(app.StartScanButton.Enable,'off'));
        refreshObjectList(app,1); controller.update();
        assert(strcmp(app.StartScanButton.Enable,'on'));
        io=struct('ReadZ',@()getZaxis_fast(hSI,'Query',true), ...
            'MoveZ',@moveZ,'Play',@play,'Blank',@()[]);
        result=startScanMapping(app,io);
        assert(strcmp(result.Status,'completed') && hSI.hMotors.samplePosition(3)==6);
        assert(app.Stage.IsReady);
        % Closing from an actual worker-motion callback must cancel cleanly,
        % including disposal while the transport is dispatching its message.
        zCount=numel(hSI.hMotors.ZCommands); lastwarn('');
        closeListener=addlistener(app.Stage,'MotionChanged',@closeDuringMotion); %#ok<NASGU> Retain listener until dispatch finishes.
        closed=startScanMapping(app,io);
        assert(strcmp(closed.Status,'cancelled'));
        assert(numel(hSI.hMotors.ZCommands)==zCount);
        [warningMessage,~]=lastwarn;
        assert(isempty(warningMessage),'Callback disposal warning: %s',warningMessage);
    end
    fprintf('testStageUI passed\n');
    function closeDuringMotion(stage,~)
        if strcmp(stage.MotionState,'Moving'), delete(app.UIFigure); end
    end
    function click(text)
        button=findall(panel,'Text',text); callback=button.ButtonPushedFcn;
        callback(button,[]);
    end
    function waitUntil(predicate,timeout)
        started=tic;
        while ~predicate()
            app.Stage.service(); drawnow; pause(0.01);
            if toc(started)>timeout, error('Test:Timeout','UI stage condition timed out.'); end
        end
    end
    function z=moveZ(target)
        result=moveZaxis_fast(hSI,target,'Type','absolute','QueryBefore',true,'QueryAfter',true);
        z=result.zAfter;
    end
    function play(~,~,service)
        controller.update(); assert(strcmp(app.StartScanButton.Enable,'off'));
        started=tic;
        % Longer than the default lease: servicing must retain ownership.
        while toc(started)<3.3, service(); drawnow; pause(0.02); end
    end

end
