function run=wpExecuteScanPlan(app,plan,io)
% Dispatch XY/Z asynchronously, verify arrivals, then finite exposure.
% IO injection permits hardware-free ordering, cancellation and fault tests.
    if isappdata(app.UIFigure,'WPScanRunning') && getappdata(app.UIFigure,'WPScanRunning')
        error('WPScan:Running','A scan is already running.');
    end
    validatePlan(plan);
    openLoop=isfield(plan.Execution.Scanning,'OpenLoopMotion') && plan.Execution.Scanning.OpenLoopMotion;
    openLoop = true;
    mosaic=isfield(plan,'AcquisitionKind') && strcmp(plan.AcquisitionKind,'mosaic');
    app.isCancelled=false; app.isPaused=false;
    stage=wpRequireStage(app); wpWaitForStageReady(app);
    frame=wpStageFrame(stage);
    if nargin<3
        assert(isfield(plan,'PreparedWaveforms'),'WPScan:Plan','Click Slice to prepare playback first.');
        current=wpScanImageIO(app,plan.Execution.ScanSettings,true);
        assert(isequaln(current.Signature,plan.Execution.Hardware),'WPScan:StalePlan', ...
            'ScanImage hardware, objective calibration or beam timing changed. Slice again.');
        io=wpScanImageIO(app,plan.Execution.ScanSettings,false,openLoop);
    end
    if openLoop && ~mosaic && isfield(io,'StreamPrepared')
        run=wpExecuteHybridScanPlan(app,plan,io);
        return;
    end
    io.Blank();
    setappdata(app.UIFigure,'WPScanRunning',true);
    setappdata(app.UIFigure,'WPScanMotionPaused',false);
    cleanup=onCleanup(@()finishScan(app,io,openLoop));
    run=struct('Status','running','LayersCompleted',0,'XYResults',{{}}, ...
        'OpenLoopMotion',openLoop,'LayerTiming',{{}},'SessionID',stage.SessionID,'StartedAt',datetime('now'),'Error','');
    pendingXY=''; issuedXY={}; currentZ=NaN; target=[]; z=[]; token=[];
    try
        if openLoop, currentZ=io.ReadZ(); end
        for t=1:numel(plan.Tiles)
            boundary();
            tile=plan.Tiles(t); target=tile.XY+frame.ZeroOffset;
            io.Blank();
            if strcmp(plan.Execution.Scanning.StartZStack,'Deep'), [~,order]=sort(tile.Z,'descend');
            else, [~,order]=sort(tile.Z,'ascend'); end
            firstLayer=true;
            for k=order
                layerClock=tic;
                tic
                boundary();
                tBoundary1Before = toc;
                fprintf("tBoundary1Before: %.5f\n", tBoundary1Before)
                z=tile.Z(k);
                if ~openLoop, currentZ=io.ReadZ(); end
                if ~isscalar(currentZ) || ~isfinite(currentZ) || abs(z-currentZ)>=800
                    error('WPScan:ZGuard','Refusing a Z move of 800 µm or more.');
                end
                if firstLayer
                    if ~openLoop, wpWaitForStageReady(app); end
                    checkReference();
                    if openLoop, pendingXY=stage.moveToAssumed(target,frame.ControlGeneration);
                    else, pendingXY=stage.moveTo(target,frame.ControlGeneration); end
                    issuedXY{end+1}=pendingXY;
                    firstLayer=false;
                end
                service();
                dispatch_s=toc(layerClock);
                tic
                token=io.MoveZ(z); % XY and Z travel concurrently
                tMovementZOnly = toc;
                fprintf("tMovementZOnly: %.5f\n", tMovementZOnly)
                if openLoop, currentZ=z; end
                % Finish positioning before plotting, allocating or uploading
                % large waveforms. Those operations can block MATLAB while
                % the moving-stage watchdog needs timely servicing.
                tic
                beforeOutput();
                tBeforeOutput = toc;
                fprintf("tBeforeOutput: %.5f\n", tBeforeOutput)
                arrival_s=toc(layerClock);
                if mosaic
                    beforeOutput(); io.Capture(t,k,z,@service,@beforeOutput);
                elseif isfield(io,'PlayPrepared')
                    wave=plan.PreparedWaveforms{tile.PreparedWaveformIDs(k)};
                    fprintf('starting play waveform...\n')
                    playbackClock=tic;
                    io.PlayPrepared(wave,tile.PreparedWaveformIDs(k),@service,@beforeOutput);
                    if isfield(wave,'N_beam') && isfield(wave,'Fs_Hz')
                        fprintf('Tile %d, layer %d (Z %.3f um): expected %.6f s, playback call %.6f s (includes setup and checks)\n', ...
                            t,k,z,double(wave.N_beam)/wave.Fs_Hz,toc(playbackClock));
                    end
                    fprintf('ending play waveform...\n')
                else
                    xy=tile.PathsXY_um{k}; laser=logical(tile.PathInfo{k}.LaserOn(:));
                    io.Play(xy,laser,@service,@beforeOutput);
                end
                run.LayerTiming{end+1}=struct('Tile',t,'Layer',k, ...
                    'BeforeDispatch_s',dispatch_s,'DispatchAndArrival_s',arrival_s-dispatch_s, ...
                    'PlaybackCall_s',toc(layerClock)-arrival_s,'Total_s',toc(layerClock));
                if isfield(io,'PlayPrepared')
                    run.LayerTiming{end}.Exposure_s=plan.PreparedWaveforms{tile.PreparedWaveformIDs(k)}.duration_s;
                    run.LayerTiming{end}.WaveformID=tile.PreparedWaveformIDs(k);
                end
                io.Blank(); run.LayersCompleted=run.LayersCompleted+1;
                app.ScanStatusLabel.Text=sprintf('Tile %d/%d · layer %d/%d',t,numel(plan.Tiles),k,numel(tile.Z));
            end
        end
        run.Status='completed';
    catch err
        % Capture before stop/cleanup can overwrite the evidence.
        try
            run.XYDiagnostics=stage.diagnostics();
            detail=stage.diagnosticText();
            if ~contains(err.message,'XY diagnostics:')
                original=err;
                err=MException(err.identifier,'%s\nXY diagnostics: %s',err.message,detail);
                err=addCause(err,original);
            end
        catch diagnosticError
            run.XYDiagnosticsError=diagnosticError.message;
        end
        try
            if isvalid(stage), stage.stop(); stage.service(); end
        catch
            % Preserve the acquisition error if the UI/transport was closed.
        end
        run.Error=err.message;
        run.ErrorIdentifier=err.identifier;
        run.ErrorReport=getReport(err,'extended','hyperlinks','off');
        if strcmp(err.identifier,'WPStage:Cancelled')
            run.Status='cancelled';
        else
            run.Status='failed'; run.Error=err.message;
            recordRun(app,run);
            throw(err);
        end
    end
    recordRun(app,run);
    function service()
        if ~isvalid(app) || ~isgraphics(app.UIFigure), error('WPStage:Cancelled','WayPoint closed.'); end
        stage.service(); drawnow;
        if ~isvalid(app) || ~isgraphics(app.UIFigure) || app.isCancelled
            error('WPStage:Cancelled','Scan cancelled.');
        end
        if ~isempty(stage.ActiveFaults), stage.assertReady(); end
        if openLoop
            for commandIndex=numel(issuedXY):-1:1
                outcome=stage.getResult(issuedXY{commandIndex});
                if ~isempty(outcome) && ~strcmp(outcome.Status,'Succeeded')
                    error('WPStage:MoveFailed','Asynchronous XY command failed: %s / %s.',outcome.Status,outcome.Code);
                elseif ~isempty(outcome)
                    run.XYResults{end+1}=outcome; issuedXY(commandIndex)=[];
                end
            end
        end
    end
    function beforeOutput()
        tBeforeOutPut_start = tic;
        boundary();
        if openLoop
            tBeforeOutPut_end = toc(tBeforeOutPut_start);
            fprintf("inside beforeOutput time: %.4f\n", tBeforeOutPut_end)
            return;
        end
        if ~isempty(pendingXY)
            result=wpWaitForStageMove(app,pendingXY);
            run.XYResults{end+1}=result; pendingXY='';
        end
        while true
            boundary();
            checkReference();
            wpCheckScanStage(app,target,frame);
            actual=io.AwaitZ(token,@service);
            if ~isscalar(actual) || ~isfinite(actual) || abs(actual-z)>.1
                error('WPScan:ZPosition','Fresh Z readback does not match the layer target.');
            end
            checkReference();
            if ~app.isPaused, break; end
        end
        wpCheckScanStage(app,target,frame);
    end
    function boundary()
        service();
        wasPaused=app.isPaused;
        if wasPaused
            io.Blank();
            issuedXY={};
            stage.stop(); io.StopZ(); wpWaitForStageReady(app);
            setappdata(app.UIFigure,'WPScanMotionPaused',true);
        end
        while app.isPaused
            service(); pause(0.02);
        end
        if wasPaused, setappdata(app.UIFigure,'WPScanMotionPaused',false); end
        checkReference();
        if wasPaused && ~isempty(target) && ~isempty(z)
            io.Blank();
            if openLoop, pendingXY=stage.moveToAssumed(target,frame.ControlGeneration);
            else, wpWaitForStageReady(app); pendingXY=stage.moveTo(target,frame.ControlGeneration); end
            issuedXY{end+1}=pendingXY;
            resumeZ=io.ReadZ();
            if ~isscalar(resumeZ) || ~isfinite(resumeZ) || abs(z-resumeZ)>=800
                error('WPScan:ZGuard','Resume Z move is unknown or exceeds the 800 um guard.');
            end
            token=io.MoveZ(z); currentZ=z;
        end
    end
    function checkReference()
        if isvalid(stage) && stage.SettingsRevision~=frame.SettingsRevision
            error('WPStage:ConfigurationChanged','XY settings changed during scanning.');
        end
        if isvalid(stage) && stage.ControlGeneration~=frame.ControlGeneration
            error('WPStage:OwnershipChanged','XY control reconnected during the scan. The run was stopped.');
        end
        if ~isvalid(stage) || ~isequaln(wpStageFrame(stage),frame)
            error('WPStage:ReferenceChanged','XY ownership, reference or settings changed during scanning.');
        end
    end
end

function recordRun(app,run)
    if isvalid(app) && isgraphics(app.UIFigure)
        setappdata(app.UIFigure,'WPLastScanRun',run);
        app.ScanStatusLabel.Text=['Scan ' run.Status];
    end
end

function finishScan(app,io,openLoop)
    if openLoop && isvalid(app) && ~isempty(app.Stage) && isvalid(app.Stage)
        try, app.Stage.stop(); app.Stage.service(); catch, end
    end
    if isfield(io,'Close'), io.Close(); end
    try
        io.Blank();
    catch
        % Preserve the original exception during best-effort beam shutdown.
    end
    try
        io.StopZ();
    catch err
        warning('WPZ:StopUnconfirmed','Z stop could not be confirmed: %s',err.message);
    end
    if isvalid(app) && isgraphics(app.UIFigure)
        setappdata(app.UIFigure,'WPScanRunning',false);
        setappdata(app.UIFigure,'WPScanMotionPaused',false);
    end
end

function validatePlan(plan)
    if ~isstruct(plan) || ~all(isfield(plan,{'Tiles','Execution'})) || isempty(plan.Tiles)
        error('WPScan:Plan','No executable tiles. Slice an object first.');
    end
    for tile=reshape(plan.Tiles,1,[])
        validateattributes(tile.XY,{'numeric'},{'size',[1 2],'real','finite'});
        validateattributes(tile.Z,{'numeric'},{'vector','nonempty','real','finite'});
        if isfield(plan,'AcquisitionKind') && strcmp(plan.AcquisitionKind,'mosaic'), continue; end
        if ~isfield(tile,'PathInfo') || ~iscell(tile.PathInfo) || numel(tile.PathInfo)~=numel(tile.Z)
            error('WPScan:Segments','Every layer must carry explicit per-segment laser state.');
        end
        if numel(tile.Z)~=numel(tile.PathsXY_um)
            error('WPScan:Layers','Every Z layer must have one scan path.');
        end
        for k=1:numel(tile.Z)
            xy=tile.PathsXY_um{k};
            validateattributes(xy,{'numeric'},{'2d','ncols',2,'real','finite'});
            if size(xy,1)<2 || any(abs(xy(:))>500)
                error('WPScan:Path','Each path needs two points within ±500 µm galvo bounds.');
            end
            info=tile.PathInfo{k};
            if ~isstruct(info) || ~isscalar(info) || ~isfield(info,'LaserOn')
                error('WPScan:Segments','Missing per-segment laser state.');
            end
            mask=info.LaserOn;
            if ~(islogical(mask) || isnumeric(mask)) || ~isreal(mask) || ~isvector(mask) || ...
                    numel(mask)~=size(xy,1)-1 || any(~isfinite(mask(:))) || any(mask(:)~=0 & mask(:)~=1)
                error('WPScan:Segments','Laser state must be a finite binary value per path segment.');
            end
        end
    end
end
