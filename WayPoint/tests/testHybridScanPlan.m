function testHybridScanPlan()
% Actual scan entry/coordinator and VirtualStage with injected stream/worker IO.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'scanning'),fullfile(root,'tests'),fullfile(root,'movement'), ...
        fullfile(root,'movement','virtualstage'),fullfile(root,'movement','zfast'));
    app=StageIntegrationTestApp(); guard=onCleanup(@()delete(app));
    seq=0; events={}; moving=false; cancel=false; closeCount=0; stopCount=0; z=0;
    stage=VirtualStage(@send,'StartTimer',false); app.Stage=stage;
    s=VirtualStage.initialState();
    s.Settings=struct('PositionStaleTimeout_s',20,'HeartbeatTimeout_s',20, ...
        'MoveTimeout_s',1,'StopTimeout_s',.1,'PositionTolerance_um',.1);
    s.SettingsValid=true; s.Position=[10 20]; s.PositionValid=true; s.PositionSource='Encoder';
    s.ConnectionState='Ready'; s.MotionState='Idle'; s.MotionSource='None';
    s.CoordinateReferenceID='reference'; s.Settled=true;
    id=stage.connect(); stage.receive(message('Handshake',id)); stage.setOrigin();
    settings=struct('StartZStack','Superficial','OpenLoopMotion',true);
    scan=struct('scan_z_spacing_um',1);
    tile=struct('XY',[4 5],'Z',[0 1 2 10 11], ...
        'PathsXY_um',{{[0 0;1 0],[0 0;2 0],[0 0;3 0],[0 0;4 0],[0 0;5 0]}}, ...
        'PathInfo',{{struct('LaserOn',true),struct('LaserOn',true),struct('LaserOn',true),struct('LaserOn',true),struct('LaserOn',true)}}, ...
        'PreparedWaveformIDs',[1 2 3 4 5]);
    tile2=tile; tile2.XY=[20 30]; tile2.Z=[0 1];
    tile2.PathsXY_um=tile2.PathsXY_um(1:2); tile2.PathInfo=tile2.PathInfo(1:2); tile2.PreparedWaveformIDs=[1 2];
    plan=struct('Tiles',[tile tile2],'PreparedWaveforms',{{struct('ID',1),struct('ID',2),struct('ID',3),struct('ID',4),struct('ID',5)}}, ...
        'Execution',struct('Scanning',settings,'ScanSettings',scan));
    io=struct('ReadZ',@readZ,'MoveZ',@moveZ,'AwaitZ',@awaitZ,'StopZ',@stopZ, ...
        'Blank',@blank,'StreamPrepared',@stream,'Close',@closeIO,'ReadFeedback',@feedback);
    run=wpExecuteScanPlan(app,plan,io);
    assert(strcmp(run.Status,'completed') && run.HybridStreaming && run.LayersCompleted==7);
    assert(numel(run.Streams)==3 && numel(run.XYResults)==2 && ~isempty(run.Feedback));
    assert(isequal(run.Streams{1}.Layers,[1 2 3]) && isequal(run.Streams{2}.Layers,[4 5]));
    assert(closeCount==1 && stopCount==1 && ~getappdata(app.UIFigure,'WPScanRunning'));
    assert(isequal(stage.Position,[30 50]));
    assert(sum(strcmp(events,'read'))==3 && sum(startsWith(events,'await:'))==6);
    assert(sum(strcmp(events,'xy'))==2);
    % XY result already proves settling; post-result jitter must not repeat that wait.
    id=stage.moveTo([31 51]); s.Settled=false; stage.receive(message('Snapshot',''));
    result=wpWaitForStageMove(app,id,false); assert(strcmp(result.Status,'Succeeded'));
    s.Settled=true; stage.receive(message('Snapshot',''));
    cancel=true; run=wpExecuteScanPlan(app,plan,io);
    assert(strcmp(run.Status,'cancelled') && closeCount==2 && ~getappdata(app.UIFigure,'WPScanRunning'));
    % Mesh layer spacing is its physical slice Z resolution, not template extrusion spacing.
    cancel=false; meshPlan=plan; meshPlan.ObjectKind='mesh';
    meshPlan.Execution.ScanSettings.slice_z_resolution_um=2;
    meshPlan.Tiles=meshPlan.Tiles(1); meshPlan.Tiles.Z=[0 2 4];
    meshPlan.Tiles.PathsXY_um=meshPlan.Tiles.PathsXY_um(1:3);
    meshPlan.Tiles.PathInfo=meshPlan.Tiles.PathInfo(1:3); meshPlan.Tiles.PreparedWaveformIDs=[1 2 3];
    meshRun=wpExecuteScanPlan(app,meshPlan,io);
    assert(meshRun.LayersCompleted==3 && numel(meshRun.Streams)==1);
    groups=wpScanLayerGroups(struct('Z',[0 1.04 2 5]),struct('StartZStack','Superficial','ZSpacing_um',1));
    assert(isequal(groups,{[1 2 3],4}));
    fprintf('PASS: hybrid entry, small-step streaming, blank/verified large moves and tiles, cancellation and XY jitter\n');
    function value=readZ(), events{end+1}='read'; value=z; end
    function token=moveZ(target), events{end+1}=sprintf('z:%g',target); z=target; token=target; end
    function value=awaitZ(token,service)
        assert(~moving,'Arrival must never be verified during streamed exposure');
        events{end+1}=sprintf('await:%g',token); service(); value=token;
    end
    function blank(), assert(~moving); events{end+1}='blank'; end
    function output=stream(waves,service,dispatch)
        moving=true;
        if cancel, app.isCancelled=true; end
        try
            pause(.11); service();
            for k=2:numel(waves), dispatch(k); service(); end
        catch err
            moving=false; rethrow(err);
        end
        moving=false;
        output=struct('Paused',false,'LayerEnds',1:numel(waves),'Generated',numel(waves));
    end
    function value=feedback()
        assert(moving); value=struct('XY_um',stage.Position,'Z_um',z,'ZPositionAge_s',0);
    end
    function closeIO(), moving=false; closeCount=closeCount+1; end
    function stopZ(), stopCount=stopCount+1; end
    function send(e)
        if strcmp(e.CommandType,'moveTo')
            events{end+1}='xy'; s.TargetPosition=e.Payload.Position;
            s.ActiveMoveID=e.CommandID; s.MotionState='Moving'; s.Settled=false;
            stage.receive(message('Accepted',e.CommandID));
            s.Position=e.Payload.Position;
            s.ActiveMoveID=''; s.Settled=true; s.MotionState='Idle';
            m=message('Result',e.CommandID);
            m.Result=struct('Status','Succeeded','Code','Reached','CompletionQuality','Verified'); stage.receive(m);
        elseif strcmp(e.CommandType,'stop')
            s.ActiveMoveID=''; s.Settled=true; s.MotionState='Idle';
            m=message('Result',e.CommandID); m.Result=struct('Status','Succeeded','Code','Stopped'); stage.receive(m);
        end
    end
    function m=message(kind,id)
        seq=seq+1;
        m=struct('Type',kind,'SessionID','session','SequenceNumber',seq,'State',s, ...
            'SampleAge_s',0,'TransportDelayBound_s',0,'CommandID',id,'Validated',true,'ProtocolVersion',1);
    end
end
