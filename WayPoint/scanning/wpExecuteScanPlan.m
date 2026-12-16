function run=wpExecuteScanPlan(app,plan,io)
% Hardware coordinator: verified XY -> ScanImage Z -> finite galvo playback.
% IO injection permits hardware-free ordering, cancellation and fault tests.
    if isappdata(app.UIFigure,'WPScanRunning') && getappdata(app.UIFigure,'WPScanRunning')
        error('WPScan:Running','A scan is already running.');
    end
    validatePlan(plan);
    stage=wpRequireStage(app); stage.service(); stage.assertReady();
    frame=wpStageFrame(stage);
    if nargin<3, io=wpScanImageIO(app,plan.Execution.ScanSettings); end
    io.Blank();
    app.isCancelled=false; app.isPaused=false;
    setappdata(app.UIFigure,'WPScanRunning',true);
    cleanup=onCleanup(@()finishScan(app,io));
    run=struct('Status','running','LayersCompleted',0,'XYResults',{{}}, ...
        'SessionID',stage.SessionID,'StartedAt',datetime('now'),'Error','');
    try
        % Read actual ScanImage Z before the first move, never an XY cache.
        currentZ=io.ReadZ();
        firstZ=plan.Tiles(1).Z;
        if strcmp(plan.Execution.Scanning.StartZStack,'Deep'), firstZ=max(firstZ);
        else, firstZ=min(firstZ); end
        if ~isscalar(currentZ) || ~isfinite(currentZ) || abs(firstZ-currentZ)>=800
            error('WPScan:ZGuard','Invalid initial Z or startup Z move of 800 µm or more.');
        end
        for t=1:numel(plan.Tiles)
            boundary();
            tile=plan.Tiles(t); target=tile.XY+frame.ZeroOffset;
            io.Blank();
            result=goToStagePath(app,tile.XY,1);
            run.XYResults{end+1}=result;
            check();
            if strcmp(plan.Execution.Scanning.StartZStack,'Deep'), [~,order]=sort(tile.Z,'descend');
            else, [~,order]=sort(tile.Z,'ascend'); end
            for k=order
                boundary(); check();
                z=tile.Z(k);
                currentZ=io.ReadZ();
                if ~isscalar(currentZ) || ~isfinite(currentZ) || abs(z-currentZ)>=800
                    error('WPScan:ZGuard','Refusing a Z move of 800 µm or more.');
                end
                currentZ=io.MoveZ(z);
                if ~isfinite(currentZ) || abs(currentZ-z)>0.05
                    error('WPScan:ZPosition','ScanImage Z readback does not match the layer target.');
                end
                check();
                xy=tile.PathsXY_um{k};
                laser=logical(tile.PathInfo{k}.LaserOn(:));
                % Group by segment state, retaining both endpoints of jumps.
                edges=[1;find(diff(laser)~=0)+1;numel(laser)+1];
                for c=1:numel(edges)-1
                    boundary(); check();
                    chunk=xy(edges(c):edges(c+1),:);
                    if isprop(app,'CurrentScanLayerAxes') && ~isempty(app.CurrentScanLayerAxes) && isgraphics(app.CurrentScanLayerAxes)
                        plot(app.CurrentScanLayerAxes,chunk(:,1),chunk(:,2));
                    end
                    io.Play(chunk,laser(edges(c)),@check);
                end
                io.Blank(); run.LayersCompleted=run.LayersCompleted+1;
                app.ScanStatusLabel.Text=sprintf('Tile %d/%d · layer %d/%d',t,numel(plan.Tiles),k,numel(tile.Z));
            end
        end
        run.Status='completed';
    catch err
        try
            if isvalid(stage), stage.stop(); stage.service(); end
        catch
            % Preserve the acquisition error if the UI/transport was closed.
        end
        run.Error=err.message;
        if strcmp(err.identifier,'WPStage:Cancelled')
            run.Status='cancelled';
        else
            run.Status='failed'; run.Error=err.message;
            recordRun(app,run);
            rethrow(err);
        end
    end
    recordRun(app,run);
    function check(), wpCheckScanStage(app,target,frame); end
    function boundary()
        drawnow;
        if ~isvalid(app) || ~isgraphics(app.UIFigure), error('WPStage:Cancelled','WayPoint closed.'); end
        if app.isCancelled, error('WPStage:Cancelled','Scan cancelled.'); end
        while app.isPaused
            stage.service(); drawnow; pause(0.02);
            if app.isCancelled, error('WPStage:Cancelled','Scan cancelled.'); end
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
    try
        io.Blank();
    catch
        % Preserve the original exception during best-effort beam shutdown.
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
