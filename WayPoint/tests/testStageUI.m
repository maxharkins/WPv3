function testStageUI(port)
% Load the actual App Designer archive with a fake ScanImage Z backend.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    hSI=struct('hMotors',StageIntegrationTestMotor()); hSICtl=struct();
    assignin('base','hSI',hSI); assignin('base','hSICtl',hSICtl);
    app=WP(); cleanup=onCleanup(@()delete(app));
    app.UIFigure.Visible='off';
    assert(~app.Config.Scanning.OpenLoopMotion && app.Config.Scanning.BlankBeamInLargeJumps);
    assert(~isempty(app.DrawMosaicButton.ButtonPushedFcn) && ~isempty(app.GrabMosaicButton.ButtonPushedFcn));
    assert(~isempty(app.ShowMosaicCheckBox.ValueChangedFcn));
    % Saved planes use calibrated spatial footprints and depth visibility.
    previewFile=[tempname '.tif']; imwrite(uint16([1 2;3 4]),previewFile);
    capture=struct('files',{{previewFile}},'metadata',struct('xyz_um',[10 20 3],'fov_um',[4 6]));
    app.SceneAxes.XLim=[-100 100]; app.SceneAxes.YLim=[-80 80];
    wpShowMosaicCapture(app,capture);
    assert(isequal(app.SceneAxes.XLim,[-100 100]) && isequal(app.SceneAxes.YLim,[-80 80]));
    wpZoomXYAxes(app,struct('VerticalScrollCount',-1),[0 0]);
    assert(max(abs(app.SceneAxes.XLim-[-100 100]/1.2))<1e-8);
    wpZoomXYAxes(app,struct('VerticalScrollCount',1),[0 0]);
    assert(max(abs(app.SceneAxes.YLim-[-80 80]))<1e-8);
    assert(isempty(app.UIFigure.WindowScrollWheelFcn));
    interactions=app.SceneAxes.Interactions;
    assert(any(arrayfun(@(i)isa(i,'matlab.graphics.interaction.interactions.PanInteraction'),interactions)));
    assert(any(arrayfun(@(i)isa(i,'matlab.graphics.interaction.interactions.ZoomInteraction'),interactions)));
    assert(strcmp(app.SceneAxes.Toolbar.Visible,'on'));
    refreshPlot(app);
    assert(max(abs(app.SceneAxes.XLim-[-100 100]))<1e-8 && max(abs(app.SceneAxes.YLim-[-80 80]))<1e-8);
    image=findall(app.SceneAxes,'Tag','WPMosaicImage');
    assert(isscalar(image) && isequal(image.XData,[8 12]) && isequal(image.YData,[23 17]));
    app.ShowOtherDepthsCheckBox.Value=true; wpRefreshMosaicImages(app);
    assert(strcmp(image.Visible,'on'));
    app.ShowMosaicCheckBox.Value=false; wpRefreshMosaicImages(app);
    assert(strcmp(image.Visible,'off'));
    delete(image);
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
    % An asynchronous manual Z jog must leave Cancel available even when XY
    % is idle/disconnected, and Cancel must confirm its stop.
    hSI.hMotors.AutoComplete=false;
    moveButtonPressed(app,'up',1); controller.update();
    assert(strcmp(app.CancelScanButton.Enable,'on'));
    callback=app.CancelScanButton.ButtonPushedFcn; callback(app.CancelScanButton,[]);
    assert(hSI.hMotors.StopCount>0 && ~hSI.hMotors.Moving);
    hSI.hMotors.AutoComplete=true;
    hSI.hMotors.samplePosition=[0 0 0]; hSI.hMotors.axesPosition=[0 0 0];
    app.isCancelled=false;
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
        z=wpGetZController(app);
        io=struct('ReadZ',@()z.read(@()app.Stage.service()), ...
            'MoveZ',@(target)z.begin(target,@()app.Stage.service()), ...
            'AwaitZ',@(token,service)z.await(token,service),'StopZ',@()z.stop(), ...
            'Play',@play,'Blank',@()[]);
        result=startScanMapping(app,io);
        assert(strcmp(result.Status,'completed') && hSI.hMotors.samplePosition(3)==6);
        assert(app.Stage.IsReady);
        % Closing from an actual worker-motion callback must cancel cleanly,
        % including disposal while the transport is dispatching its message.
        zCount=numel(hSI.hMotors.ZCommands); stops=hSI.hMotors.StopCount; lastwarn('');
        hSI.hMotors.AutoComplete=false;
        closeListener=addlistener(app.Stage,'MotionChanged',@closeDuringMotion); %#ok<NASGU> Retain listener until dispatch finishes.
        closed=startScanMapping(app,io);
        assert(strcmp(closed.Status,'cancelled'));
        assert(numel(hSI.hMotors.ZCommands)<=zCount+1);
        if numel(hSI.hMotors.ZCommands)>zCount
            assert(hSI.hMotors.StopCount>stops && ~hSI.hMotors.Moving);
        end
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
    function play(~,~,service,beforeOutput)
        beforeOutput();
        controller.update(); assert(strcmp(app.StartScanButton.Enable,'off'));
        generation=app.Stage.ControlGeneration;
        % Simulate a blocking NI call longer than the idle lease interval.
        % XY is already verified stationary; this must not reconnect it.
        System.Threading.Thread.Sleep(int32(3500));
        service();
        started=tic;
        % Longer than the default lease: servicing must retain ownership.
        while toc(started)<3.3, service(); drawnow; pause(0.02); end
        assert(app.Stage.ControlGeneration==generation);
    end

end
