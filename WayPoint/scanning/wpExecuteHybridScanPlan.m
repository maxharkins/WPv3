function run=wpExecuteHybridScanPlan(app,plan,io)
% Stream small within-tile Z steps; use verified beam-off transfers otherwise.
    stage=wpRequireStage(app); frame=wpStageFrame(stage);
    app.isCancelled=false; app.isPaused=false;
    setappdata(app.UIFigure,'WPScanRunning',true);
    setappdata(app.UIFigure,'WPScanMotionPaused',false);
    guard=onCleanup(@()finishHybridScan(app,io));
    run=struct('Status','running','OpenLoopMotion',true,'HybridStreaming',true, ...
        'LayersCompleted',0,'XYResults',{{}},'Streams',{{}},'Feedback',{{}}, ...
        'StartedAt',datetime('now'),'Error','');
    settings=plan.Execution.Scanning;
    settings.ZSpacing_um=plan.Execution.ScanSettings.scan_z_spacing_um;
    if isfield(plan,'ObjectKind') && strcmp(plan.ObjectKind,'mesh')
        settings.ZSpacing_um=plan.Execution.ScanSettings.slice_z_resolution_um;
    end
    token=[]; target=[]; feedbackClock=tic;
    try
        for t=1:numel(plan.Tiles)
            waitPaused();
            tile=plan.Tiles(t); target=tile.XY+frame.ZeroOffset;
            groups=wpScanLayerGroups(tile,settings);
            io.Blank();
            for g=1:numel(groups)
                waitPaused();
                layers=groups{g}; waves=plan.PreparedWaveforms(tile.PreparedWaveformIDs(layers));
                % Carry layer identity into the stream for live timing output.
                for j=1:numel(layers)
                    waves{j}.TimingTile=t;
                    waves{j}.TimingLayer=layers(j);
                    waves{j}.TimingZ_um=tile.Z(layers(j));
                end
                zTarget=tile.Z(layers(1));
                current=io.ReadZ(); checkJump(current,zTarget);
                if g==1
                    wpWaitForStageReady(app); checkFrame();
                    disp(target)
                    id=stage.moveTo(target,frame.ControlGeneration);
                end
                zDispatchClock=tic;
                token=io.MoveZ(zTarget); % XY and boundary Z travel concurrently.
                fprintf('Tile %d, layer %d (Z %.3f um): initial Z dispatch call %.6f s (before stream starts)\n', ...
                    t,layers(1),zTarget,toc(zDispatchClock));
                if g==1, run.XYResults{end+1}=wpWaitForStageMove(app,id,false); end
                verifyBoundary(zTarget);
                while ~isempty(waves)
                    runClock=tic;
                    record=io.StreamPrepared(waves,@service,@dispatch);
                    run.Streams{end+1}=struct('Tile',t,'Layers',layers,'Output',record,'Wall_s',toc(runClock));
                    completed=sum(record.LayerEnds<=record.Generated);
                    run.LayersCompleted=run.LayersCompleted+completed;
                    app.ScanStatusLabel.Text=sprintf('Tile %d/%d: %d layers completed',t,numel(plan.Tiles),run.LayersCompleted);
                    if ~record.Paused, break; end
                    [waves,keep]=wpRemainingStreamWaves(waves,record.Generated);
                    layers=layers(keep);
                    io.StopZ();
                    setappdata(app.UIFigure,'WPScanMotionPaused',true);
                    waitPaused();
                    setappdata(app.UIFigure,'WPScanMotionPaused',false);
                    if isempty(waves), break; end
                    current=io.ReadZ(); zTarget=tile.Z(layers(1)); checkJump(current,zTarget);
                    zDispatchClock=tic; token=io.MoveZ(zTarget);
                    fprintf('Tile %d, layer %d (Z %.3f um): resume Z dispatch call %.6f s (before stream starts)\n', ...
                        t,layers(1),zTarget,toc(zDispatchClock));
                    verifyBoundary(zTarget);
                end
                io.Blank(); % Group ends at calibrated OFF with retained NI tasks.
                % Drain the last asynchronous Z request while beam is OFF,
                % before a larger jump, XY transfer, or scan completion.
                io.AwaitZ(token,@serviceWithoutPause);
            end
        end
        run.Status='completed';
    catch err
        disp(run.LayersCompleted)
        try, stage.stop(); stage.service(); catch, end
        run.Error=err.message; run.ErrorIdentifier=err.identifier;
        if strcmp(err.identifier,'WPStage:Cancelled')
            run.Status='cancelled';
        else
            run.Status='failed'; saveRun(); rethrow(err);
        end
    end
    saveRun();
    function dispatch(next)
        checkJump(tile.Z(layers(next-1)),tile.Z(layers(next)));
        token=io.MoveZ(tile.Z(layers(next))); % No arrival check on small steps.
    end
    function verifyBoundary(zTarget)
        wpCheckScanStage(app,target,frame);
        actual=io.AwaitZ(token,@serviceWithoutPause);
        assert(isfinite(actual) && abs(actual-zTarget)<=.1,'WPScan:ZPosition','Boundary Z does not match requested position.');
        checkFrame(); wpCheckScanStage(app,target,frame);
    end
    function service()
        serviceWithoutPause();
        if app.isPaused, error('WPScan:Paused','Pause requested during buffered output.'); end
        if toc(feedbackClock)>=.1 && isfield(io,'ReadFeedback')
            sample=io.ReadFeedback(); sample.Tile=t; sample.Elapsed_s=toc(runClock);
            run.Feedback{end+1}=sample; feedbackClock=tic;
        end
    end
    function serviceWithoutPause()
        if ~isvalid(app) || ~isgraphics(app.UIFigure), error('WPStage:Cancelled','WayPoint closed.'); end
        stage.service(); drawnow;
        if ~isvalid(app) || ~isgraphics(app.UIFigure) || app.isCancelled, error('WPStage:Cancelled','Scan cancelled.'); end
        checkFrame();
        if ~isempty(stage.ActiveFaults), stage.assertReady(); end
    end
    function waitPaused()
        serviceWithoutPause();
        while app.isPaused, serviceWithoutPause(); pause(.01); end
    end
    function checkFrame()
        assert(isvalid(stage) && isvalid(app) && app.Stage==stage && isequaln(wpStageFrame(stage),frame), ...
            'WPStage:ReferenceChanged','XY ownership, reference or settings changed during the scan.');
    end
    function saveRun()
        if isvalid(app) && isgraphics(app.UIFigure)
            setappdata(app.UIFigure,'WPLastScanRun',run); app.ScanStatusLabel.Text=['Scan ' run.Status];
        end
    end

end
function checkJump(from,to)
    assert(isscalar(from) && isfinite(from) && isfinite(to) && abs(to-from)<800, ...
        'WPScan:ZGuard','Refusing an unknown Z position or a move of 800 um or more.');
end

function finishHybridScan(app,io)
    % Close clears tasks only at scan termination, never at a layer/tile.
    try, if isfield(io,'Close'), io.Close(); end
    catch err, warning('WPScan:Cleanup','Output cleanup: %s',err.message); end
    try, io.Blank(); catch, end
    try, io.StopZ(); catch err, warning('WPZ:StopUnconfirmed','%s',err.message); end
    if isvalid(app) && isgraphics(app.UIFigure)
        setappdata(app.UIFigure,'WPScanRunning',false);
        setappdata(app.UIFigure,'WPScanMotionPaused',false);
    end
end
