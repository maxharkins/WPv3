function testStageIntegration()
% Real VirtualStage with synthetic worker messages; ScanImage/beam calls mocked.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    app=StageIntegrationTestApp(); cleanup=onCleanup(@()delete(app));
    motor=StageIntegrationTestMotor(); app.hSI=struct('hMotors',motor);
    stage=VirtualStage(@send,'StartTimer',false); played={}; zStops=0; wrongZ=false;
    deferXY=false; heldXY=[];
    app.Stage=stage; seq=0; order={}; completion='Verified'; cancel=false; playMode='normal'; blanks=0;
    s=VirtualStage.initialState();
    s.Settings=struct('PositionStaleTimeout_s',20,'HeartbeatTimeout_s',20, ...
        'MoveTimeout_s',1,'StopTimeout_s',0.1,'PositionTolerance_um',0.1);
    s.SettingsValid=true; s.Position=[10 20]; s.PositionValid=true;
    s.PositionSource='Encoder'; s.ConnectionState='Ready'; s.MotionState='Idle';
    s.MotionSource='None'; s.CoordinateReferenceID='reference'; s.Settled=true;
    id=stage.connect(); stage.receive(message('Handshake',id));
    stage.setOrigin(); assert(isequal(stage.ZeroOffset,[10 20]));
    % UI XY requests use user coordinates, not a mutable cached XYZ vector.
    id=moveStage(app,[1 2]); result=wpWaitForStageMove(app,id);
    assert(isequal(stage.Position,[11 22]) && strcmp(result.Status,'Succeeded'));
    assert(isempty(motor.ZCommands));
    moveButtonPressed(app,'up',3);
    assert(isequal(motor.ZCommands,-3) && isequal(stage.Position,[11 22]));
    assert(isempty(motor.QueryMasks) || all(motor.QueryMasks(:,1:2)==0,'all'));
    p=wpReadStagePosition(app); assert(isequal(p,[1 2 -3]));
    % A legacy stage-path third column must not issue an implicit Z command.
    before=numel(motor.ZCommands); goToStagePath(app,[2 3 999],1);
    assert(numel(motor.ZCommands)==before);
    tile=struct('XY',[4 5],'Z',[1 2],'PathsXY_um',{{[0 0;1 0;2 0],[0 0;1 0;2 0]}}, ...
        'PathInfo',{{struct('LaserOn',[true;false]),struct('LaserOn',[true;true])}});
    plan=struct('Tiles',tile,'Execution',struct('ScanSettings',struct(), ...
        'Scanning',struct('StartZStack','Deep')));
    io=struct('ReadZ',@readZ,'MoveZ',@moveZ,'AwaitZ',@awaitZ, ...
        'StopZ',@stopZ,'Play',@play,'Blank',@blank);
    order={}; deferXY=true; run=wpExecuteScanPlan(app,plan,io); deferXY=false;
    assert(strcmp(run.Status,'completed') && run.LayersCompleted==2);
    assert(isequal(order,{'read','xy','z2','play-on','read','z1','play-masked'}));
    assert(~getappdata(app.UIFigure,'WPScanRunning'));
    assert(zStops==1);
    playMode='stale-during-exposure';
    generation=stage.ControlGeneration;
    run=wpExecuteScanPlan(app,plan,io);
    assert(strcmp(run.Status,'completed') && stage.ControlGeneration==generation);
    playMode='normal';
    % Open-loop acquisition ignores arrival/readback and polls no layer Z.
    openPlan=plan; openPlan.Execution.Scanning.OpenLoopMotion=true;
    wrongZ=true; playMode='displace'; order={};
    run=wpExecuteScanPlan(app,openPlan,io);
    assert(strcmp(run.Status,'completed') && run.OpenLoopMotion);
    assert(sum(strcmp(order,'read'))==1 && numel(run.LayerTiming)==2);
    % Mosaics use the same policy, with capture replacing galvo playback.
    mosaicPlan=openPlan;
    mosaicPlan.Tiles=rmfield(mosaicPlan.Tiles,{'PathsXY_um','PathInfo'});
    mosaicIO=rmfield(io,'Play'); mosaicIO.Capture=@capture;
    captures=0; order={};
    run=wpExecuteMosaicPlan(app,mosaicPlan,mosaicIO);
    assert(strcmp(run.Status,'completed') && captures==2);
    assert(sum(strcmp(order,'read'))==1);
    playMode='normal';
    % A native mosaic performs one full GRAB per XY tile and never dispatches Z.
    nativePlan=mosaicPlan; nativePlan.Imaging=struct('NativeScanImage',true);
    nativeIO=struct('Capture',@nativeCapture); nativeCaptures=0; order={};
    run=wpExecuteMosaicPlan(app,nativePlan,nativeIO);
    assert(strcmp(run.Status,'completed') && nativeCaptures==numel(nativePlan.Tiles));
    assert(~any(strcmp(order,'read')) && ~any(startsWith(order,'z')));
    nativePlan.Execution.Scanning.OpenLoopMotion=false; nativeCaptures=0;
    run=wpExecuteMosaicPlan(app,nativePlan,nativeIO);
    assert(strcmp(run.Status,'completed') && nativeCaptures==numel(nativePlan.Tiles));
    wrongZ=true; order={}; beforeStops=zStops;
    mustFail(@()wpExecuteScanPlan(app,plan,io),'WPScan:ZPosition');
    assert(~any(startsWith(order,'play')) && zStops>beforeStops);
    wrongZ=false;
    originalSI=app.hSI; app.hSI=struct('acqState','focus');
    mustFail(@()wpScanImageIO(app,struct()),'WPScan:ScanImageBusy');
    app.hSI=originalSI;
    % Queued/programmatic manual commands cannot bypass the scan lock.
    setappdata(app.UIFigure,'WPScanRunning',true); beforeZ=motor.ZCommands; order={};
    mustFail(@()moveStage(app,[0 0]),'WPStage:ScanRunning');
    mustFail(@()moveButtonPressed(app,'up',5),'WPStage:ScanRunning');
    assert(isequal(motor.ZCommands,beforeZ) && isempty(order));
    setappdata(app.UIFigure,'WPScanRunning',false);
    % Corrupt/missing laser metadata must fail before any hardware activity.
    invalid=plan; invalid.Tiles.PathInfo{1}.LaserOn=[true NaN]; order={};
    mustFail(@()wpExecuteScanPlan(app,invalid,io),'WPScan:Segments'); assert(isempty(order));
    invalid.Tiles=rmfield(invalid.Tiles,'PathInfo');
    mustFail(@()wpExecuteScanPlan(app,invalid,io),'WPScan:Segments'); assert(isempty(order));
    % Estimated completion cannot reach Z or playback.
    order={}; completion='EstimatedCompletion';
    mustFail(@()wpExecuteScanPlan(app,plan,io),'WPStage:UnverifiedMove');
    assert(~any(startsWith(order,'play'))); % both moves may start; exposure must wait for verified XY
    completion='Verified';
    % A same-worker ownership handshake still invalidates the scan's control
    % generation, even if coordinate origin and reported position are intact.
    frame=wpStageFrame(stage); target=stage.Position;
    s.Settled=false; s.MotionState='Settling'; stage.receive(message('Snapshot',''));
    wpCheckScanStage(app,target,frame); % idle jitter does not revoke accepted arrival
    s.Position=target+[1.01 0]; stage.receive(message('Snapshot',''));
    mustFail(@()wpCheckScanStage(app,target,frame),'WPStage:MovedDuringScan');
    s.Position=target; s.Settled=true; s.MotionState='Idle'; stage.receive(message('Snapshot',''));
    connectID=stage.connect(); stage.receive(message('Handshake',connectID));
    mustFail(@()wpCheckScanStage(app,target,frame),'WPStage:OwnershipChanged');
    count=numel(order);
    mustFail(@()goToStagePath(app,[1 2],1,frame.ControlGeneration),'WPStage:OwnershipChanged');
    assert(numel(order)==count); % ownership changes cannot issue a move
    % Cancellation during XY also prevents Z/playback and clears the run lock.
    cancel=true; order={}; run=wpExecuteScanPlan(app,plan,io);
    assert(strcmp(run.Status,'cancelled'));
    assert(~any(startsWith(order,'z')) && ~any(startsWith(order,'play')));
    assert(~getappdata(app.UIFigure,'WPScanRunning'));
    cancel=false; app.isCancelled=false;
    % Finite DAQ waits service the lease and propagate stage/abort errors.
    task=StageIntegrationTestTask(); calls=0;
    wpWaitForPlayback(task,0.1,@service);
    assert(calls>=3);
    task=StageIntegrationTestTask();
    mustFail(@()wpWaitForPlayback(task,1,@()error('WPStage:Cancelled','cancelled')),'WPStage:Cancelled');
    % External XY displacement during playback aborts before emitting a chunk.
    playMode='displace'; order={}; beforeBlank=blanks;
    mustFail(@()wpExecuteScanPlan(app,plan,io),'WPStage:MovedDuringScan');
    assert(~any(startsWith(order,'play')) && blanks>beforeBlank);
    assert(~getappdata(app.UIFigure,'WPScanRunning'));
    playMode='reconfigure'; order={};
    mustFail(@()wpExecuteScanPlan(app,plan,io),'WPStage:ConfigurationChanged');
    assert(~any(startsWith(order,'play')));
    playMode='normal';
    % The source object/settings guard rejects a stale plan before hardware IO.
    source=WPScene.createObject('polygon','test','Polygon',polyshape([0 1 1 0],[0 0 1 1]),'ZRange',[0 0]);
    other=source; other.ID=char(java.util.UUID.randomUUID()); other.Name='other';
    app.hScene=WPScene({source,other});
    setappdata(app.ObjectListBox,'WPSelectedObjectID',source.ID);
    plan.Execution.Object=source; plan.Execution.ObjectiveId='test';
    app.Config=struct('ObjectiveId','test','Scanning',plan.Execution.Scanning);
    app.hScanPlan=plan;
    % Slice's preparation entry point stores the mask; Start must consume
    % exactly that stored layer geometry/mask without splitting it at jumps.
    sliced=plan; sliced.IsExtrusionTemplate=false;
    wpPrepareScanPlan(app,@(~,~)sliced);
    stored=app.hScanPlan; played={}; order={};
    [enabled,reason]=wpScanStartAvailability(app);
    assert(enabled && contains(reason,'sliced plan'));
    setappdata(app.UIFigure,'WPScanRunning',true);
    [enabled,reason]=wpScanStartAvailability(app);
    assert(~enabled && contains(reason,'already running'));
    setappdata(app.UIFigure,'WPScanRunning',false);
    app.hScanPlan=[];
    [enabled,reason]=wpScanStartAvailability(app);
    assert(~enabled && contains(reason,'click Slice'));
    app.hScanPlan=stored;
    s.SettingsValid=false; stage.receive(message('Snapshot',''));
    [enabled,reason]=wpScanStartAvailability(app);
    assert(~enabled && contains(reason,'motion settings'));
    s.SettingsValid=true; s.ActiveMoveID='pending-test-move'; stage.receive(message('Snapshot',''));
    [enabled,reason]=wpScanStartAvailability(app);
    assert(~enabled && contains(reason,'pending-test-move'));
    s.ActiveMoveID=''; stage.receive(message('Snapshot',''));
    result=startScanMapping(app,io);
    assert(strcmp(result.Status,'completed') && numel(played)==2);
    assert(isequaln(app.hScanPlan,stored));
    assert(isequal(played{1}.XY,stored.Tiles.PathsXY_um{2}));
    assert(isequal(played{1}.LaserOn,stored.Tiles.PathInfo{2}.LaserOn));
    assert(isequal(played{2}.XY,stored.Tiles.PathsXY_um{1}));
    assert(isequal(played{2}.LaserOn,stored.Tiles.PathInfo{1}.LaserOn));
    app.Config.Scanning.OpenLoopMotion=true;
    result=startScanMapping(app,io);
    assert(strcmp(result.Status,'completed') && result.OpenLoopMotion);
    assert(isequaln(app.hScanPlan,stored)); % policy changes do not re-slice
    app.Config.Scanning=rmfield(app.Config.Scanning,'OpenLoopMotion');

    setappdata(app.ObjectListBox,'WPSelectedObjectID',other.ID);
    [enabled,reason]=wpScanStartAvailability(app);
    assert(~enabled && contains(reason,'Select the object'));
    assert(~wpScanPlanMatchesSelection(app));
    mustFail(@()startScanMapping(app),'WPScan:SelectionChanged');
    setappdata(app.ObjectListBox,'WPSelectedObjectID',source.ID);
    assert(wpScanPlanMatchesSelection(app));
    settings=source.ScanSettings; settings.power_pct=1;
    app.hScene.setScanSettings(1,settings);
    mustFail(@()startScanMapping(app),'WPScan:StalePlan');
    % Closing the UI during serviced playback cancels without cleanup warnings.
    playMode='close'; run=wpExecuteScanPlan(app,plan,io);
    assert(strcmp(run.Status,'cancelled'));
    % Plan execution captures its session objective rather than global preferences.
    [~,~,m20]=micronsToDegrees([],[],[],'olympus-20x-095w');
    [~,~,m10]=micronsToDegrees([],[],[],'olympus-10x-030');
    p20=wpObjectiveProfile('olympus-20x-095w'); p10=wpObjectiveProfile('olympus-10x-030');
    assert(abs(m20.a1/m10.a1-p10.Coefficient_um/p20.Coefficient_um)<1e-10);
    fprintf('testStageIntegration passed\n');
    function send(e)
        switch e.CommandType
            case 'moveTo'
                order{end+1}='xy';
                s.TargetPosition=e.Payload.Position; s.ActiveMoveID=e.CommandID;
                s.MotionState='Moving'; s.Settled=false;
                stage.receive(message('Accepted',e.CommandID));
                if deferXY, heldXY=e; else, completeXY(e); end
            case 'stop'
                s.MotionState='Idle'; s.Settled=true; s.ActiveMoveID='';
                r=message('Result',e.CommandID); r.Result=struct('Status','Succeeded','Code','Stopped'); stage.receive(r);
        end
    end
    function completeXY(e)
        s.Position=s.TargetPosition; s.ActiveMoveID=''; s.MotionState='Idle'; s.Settled=true;
        r=message('Result',e.CommandID);
        r.Result=struct('Status','Succeeded','Code','Reached','CompletionQuality',completion);
        if cancel, app.isCancelled=true; end
        stage.receive(r);
    end
    function m=message(type,id)
        seq=seq+1;
        m=struct('Type',type,'SessionID','session','SequenceNumber',seq, ...
            'State',s,'SampleAge_s',0,'TransportDelayBound_s',0,'CommandID',id, ...
            'Validated',true,'ProtocolVersion',1);
    end
    function z=readZ(), order{end+1}='read'; z=0; end
    function z=moveZ(z)
        order{end+1}=['z' num2str(z)];
        % Completion is withheld until Z dispatch: a sequential XY-then-Z
        % implementation would block here and fail the test.
        if ~isempty(heldXY), e=heldXY; heldXY=[]; completeXY(e); end
    end
    function actual=awaitZ(token,check)
        check(); actual=token+double(wrongZ);
    end
    function stopZ(), zStops=zStops+1; end
    function play(points,laser,check,beforeOutput)
        assert(numel(laser)==size(points,1)-1);
        if strcmp(playMode,'displace')
            s.Position=[99 99]; stage.receive(message('Snapshot',''));
        elseif strcmp(playMode,'reconfigure')
            s.SettingsRevision=s.SettingsRevision+1; stage.receive(message('Snapshot',''));
        elseif strcmp(playMode,'close')
            delete(app.UIFigure);
        end
        check();
        beforeOutput();
        if strcmp(playMode,'stale-during-exposure')
            stale=message('Snapshot',''); stale.SampleAge_s=21; stage.receive(stale);
            check(); % temporary stale feedback does not abort buffered exposure
            stage.receive(message('Snapshot',''));
        end
        played{end+1}=struct('XY',points,'LaserOn',laser);
        if all(laser), order{end+1}='play-on'; else, order{end+1}='play-masked'; end
    end
    function capture(~,~,~,check,beforeCapture)
        check(); beforeCapture(); captures=captures+1;
    end
    function nativeCapture(~,check,beforeCapture)
        check(); beforeCapture(); nativeCaptures=nativeCaptures+1;
    end
    function blank(), blanks=blanks+1; end
    function service(), calls=calls+1; end
end
function mustFail(f,id)
    try
        f(); error('Test:Expected','Expected failure.');
    catch err
        assert(strcmp(err.identifier,id),'Expected %s, got %s: %s',id,err.identifier,err.message);
    end
end
