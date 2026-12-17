function run=wpExecuteScanPlan(app,plan,io)
% Dispatch XY/Z asynchronously, verify arrivals, then finite exposure.
% IO injection permits hardware-free ordering, cancellation and fault tests.
    if isappdata(app.UIFigure,'WPScanRunning') && getappdata(app.UIFigure,'WPScanRunning')
        error('WPScan:Running','A scan is already running.');
    end
    validatePlan(plan);
    app.isCancelled=false; app.isPaused=false;
    stage=wpRequireStage(app); wpWaitForStageReady(app);
    frame=wpStageFrame(stage);
    if nargin<3
        assert(isfield(plan,'PreparedWaveforms'),'WPScan:Plan','Click Slice to prepare playback first.');
        current=wpScanImageIO(app,plan.Execution.ScanSettings,true);
        assert(isequaln(current.Signature,plan.Execution.Hardware),'WPScan:StalePlan', ...
            'ScanImage hardware, objective calibration or beam timing changed. Slice again.');
        io=wpScanImageIO(app,plan.Execution.ScanSettings);
    end
    io.Blank();
    setappdata(app.UIFigure,'WPScanRunning',true);
    cleanup=onCleanup(@()finishScan(app,io));
    run=struct('Status','running','LayersCompleted',0,'XYResults',{{}}, ...
        'LayerTiming',{{}},'SessionID',stage.SessionID,'StartedAt',datetime('now'),'Error','');
    pendingXY='';
    try
        for t=1:numel(plan.Tiles)
            boundary();
            tile=plan.Tiles(t); target=tile.XY+frame.ZeroOffset;
            io.Blank();
            if strcmp(plan.Execution.Scanning.StartZStack,'Deep'), [~,order]=sort(tile.Z,'descend');
            else, [~,order]=sort(tile.Z,'ascend'); end
            firstLayer=true;
            for k=order
                layerClock=tic;
                boundary();
                z=tile.Z(k);
                currentZ=io.ReadZ();
                if ~isscalar(currentZ) || ~isfinite(currentZ) || abs(z-currentZ)>=800
                    error('WPScan:ZGuard','Refusing a Z move of 800 µm or more.');
                end
                if firstLayer
                    wpWaitForStageReady(app); checkReference();
                    pendingXY=stage.moveTo(target,frame.ControlGeneration);
                    firstLayer=false;
                end
                service();
                dispatch_s=toc(layerClock);
                token=io.MoveZ(z); % XY and Z travel concurrently
                % Finish positioning before plotting, allocating or uploading
                % large waveforms. Those operations can block MATLAB while
                % the moving-stage watchdog needs timely servicing.
                beforeOutput();
                arrival_s=toc(layerClock);
                if isfield(io,'PlayPrepared')
                    io.PlayPrepared(plan.PreparedWaveforms{tile.PreparedWaveformIDs(k)},tile.PreparedWaveformIDs(k),@service,@beforeOutput);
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
            rethrow(err);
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
    end
    function beforeOutput()
        boundary();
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
        while app.isPaused
            service(); pause(0.02);
        end
        checkReference();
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

function finishScan(app,io)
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
    if isvalid(app) && isgraphics(app.UIFigure), setappdata(app.UIFigure,'WPScanRunning',false); end
end

function validatePlan(plan)
    if ~isstruct(plan) || ~all(isfield(plan,{'Tiles','Execution'})) || isempty(plan.Tiles)
        error('WPScan:Plan','No executable tiles. Slice an object first.');
    end
    for tile=reshape(plan.Tiles,1,[])
        validateattributes(tile.XY,{'numeric'},{'size',[1 2],'real','finite'});
        validateattributes(tile.Z,{'numeric'},{'vector','nonempty','real','finite'});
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
