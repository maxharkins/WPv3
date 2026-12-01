function result = calibrateStageImage(app,center,varargin)
%CALIBRATESTAGEIMAGE Automated XY image calibration and return-error survey.
% First place ONE stable, unique, high-contrast feature at center, focus at
% the intended zoom, stop acquisition, then call:
% result=calibrateStageImage(hWP,[x y],'ImagingPower_pct',YOUR_IMAGING_POWER);
% center=[] uses fresh measured XY. No marks or ablation waveforms are fired.
% One native slow-stack GRAB: one fixed-depth slice per XY waypoint.
% ROI selection and tracking happen after the GRAB. Requires Image Processing Toolbox.
% Stop button aborts; no automatic return move on cancellation or failure.
    ip=inputParser;
    addParameter(ip,'ImagingPower_pct',[],@(x)isnumeric(x)&&isscalar(x)&&isfinite(x)&&x>=0&&x<=100);
    addParameter(ip,'FullSurvey',false,@(x)islogical(x)&&isscalar(x));
    addParameter(ip,'Radius_um',[],@(x)isempty(x)||(isscalar(x)&&isfinite(x)&&x>0));
    addParameter(ip,'Repeats',2,@(x)isscalar(x)&&isfinite(x)&&x>=2&&x==floor(x));
    addParameter(ip,'Settle_s',.3,@(x)isscalar(x)&&isfinite(x)&&x>=0);
    addParameter(ip,'LateDelay_s',1,@(x)isscalar(x)&&isfinite(x)&&x>0);
    addParameter(ip,'SliceInterval_s',2,@(x)isscalar(x)&&isfinite(x)&&x>0);
    addParameter(ip,'MinCorrelation',.65,@(x)isscalar(x)&&x>0&&x<=1);
    addParameter(ip,'MinPeakMargin',.05,@(x)isscalar(x)&&x>=0&&x<1);
    addParameter(ip,'ROI',[],@(x)isempty(x)||(isnumeric(x)&&numel(x)==4&&all(isfinite(x))));
    addParameter(ip,'SaveDir','',@(x)ischar(x)||(isstring(x)&&isscalar(x)));
    addParameter(ip,'ReferenceOnly',false,@(x)islogical(x)&&isscalar(x));
    parse(ip,varargin{:});o=ip.Results;
    % ImagingPower_pct is accepted for compatibility; ScanImage owns power.
    if exist('normxcorr2','file')~=2,error('WPCal:Toolbox','Image Processing Toolbox is required.');end
    diagnosticFile=fullfile(tempdir,'waypoint-stage-image-calibration.log');
    calibrationCheckpoint(diagnosticFile,'ENTER calibration; no hardware calls yet',true);
    fprintf('Calibration diagnostic log: %s\n',diagnosticFile);
    si=app.hSI;
    calibrationCheckpoint(diagnosticFile,'Before wpGetStageClient');
    client=wpGetStageClient(app);cancel=false;
    if ~strcmpi(si.acqState,'idle'),error('WPCal:Busy','Stop ScanImage before calibration.');end
    if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true),error('WPCal:Busy','Another WP workflow owns the stage.');end
    calibrationCheckpoint(diagnosticFile,'Before waiting for stage telemetry');
    state=client.waitForFresh(10,@()false);client.assertReady();
    calibrationCheckpoint(diagnosticFile,'Stage telemetry ready');
    if state.moving||~isempty(state.active_id),error('WPCal:Busy','Wait for stage motion to finish.');end
    if isempty(center),center=state.reported_xy_um(:).';end
    validateattributes(center,{'numeric'},{'real','finite','numel',2});center=center(:).';
    if any(abs(center-state.reported_xy_um(:).')>2)
        error('WPCal:Center','Move to the supplied center and place the feature before starting.');
    end
    zoom=double(si.hRoiManager.scanZoomFactor);fov=zoom2microns(zoom);
    if isempty(o.Radius_um),o.Radius_um=.15*fov;end
    if o.Radius_um>.3*fov,error('WPCal:Radius','Keep Radius_um <= 30%% of the nominal FOV so the feature stays visible.');end
    r=o.Radius_um;
    bounds.Tiles=struct('XY',num2cell(center+r*[-1 -1;-1 1;1 -1;1 1],2));
    wpCheckChannelBounds(bounds,state.software_bounds_um);
    channels=double(si.hChannels.channelSave(:).');
    if isempty(channels),error('WPCal:Channels','Select at least one channel to save in ScanImage.');end
    % Read acquisition flags only; never query motors or configure stacks.
    if si.hStackManager.enable
        error('WPCal:StackEnabled','Disable stack acquisition in ScanImage; use ordinary fixed-focus 2-D imaging.');
    end
    if si.hStackManager.framesPerSlice~=1
        error('WPCal:FrameCount','Set ScanImage to one frame per GRAB before starting.');
    end
    session=state.session;
    if isempty(o.SaveDir)
        ctx=wpEnsureDailyExperimentFolder('Create',true);root=fullfile(ctx.dayDir,'log');
    else
        root=char(o.SaveDir);
    end
    folder=fullfile(root,['stage-image-cal-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS'))]);
    mkdir(folder);raw=fullfile(folder,'raw');mkdir(raw);
    old=struct('logging',si.hChannels.loggingEnable,'path',si.hScan2D.logFilePath, ...
        'stem',si.hScan2D.logFileStem);
    fig=[];roi=[];samples=table();tstart=tic;captureNumber=0;
    result=struct('status','running','center_um',center,'options',o,'zoom',zoom, ...
        'focusMode','Native slow stack with zero Z step; ScanImage manages Z', ...
        'channel',channels(1),'session',session,'samples',samples,'folder',folder, ...
        'diagnosticFile',diagnosticFile);
    guard=onCleanup(@()restoreCalibration(si,client,app,old));
    setappdata(app.UIFigure,'WPStageScanActive',true);
    try
        si.hChannels.loggingEnable=true;
        calibrationCheckpoint(diagnosticFile,'Before creating progress figure');
        fig=figure('Name','Stage/image calibration — STOP closes without returning','NumberTitle','off', ...
            'CloseRequestFcn',@stopRun);
        uicontrol(fig,'Style','pushbutton','String','STOP','Units','normalized', ...
            'Position',[.01 .01 .15 .06],'Callback',@stopRun);
        % Acquisition is completed before ROI selection or feature processing.
        waypoints=wpStageCalibrationWaypoints(center,r,o.Repeats,o.FullSurvey);
        if o.ReferenceOnly,waypoints=waypoints(1,:);end
        result.waypoints=waypoints;saveRun();
        [frames,reported,times]=captureWaypoints();
        reference=frames{1};ax=axes(fig,'Position',[.1 .15 .8 .8]);
        if o.ReferenceOnly
            imagesc(ax,reference);axis(ax,'image');colormap(ax,gray);
            title(ax,'Reference-only diagnostic: no XY moves were requested');
            result.status='reference-only';saveRun();
            calibrationCheckpoint(diagnosticFile,'Reference-only diagnostic completed; no XY moves');
            set(fig,'CloseRequestFcn','closereq');
            set(findall(fig,'Style','pushbutton'),'Callback',[],'Enable','off');
            clear guard;
            return;
        end
        imagesc(ax,reference);axis(ax,'image');colormap(ax,gray);title(ax,'Draw a tight box around ONE unique feature; double-click to accept');
        if isempty(o.ROI)
            roi=drawrectangle(ax);wait(roi);check();box=roi.Position;delete(roi);
        else
            box=o.ROI;
        end
        x1=max(1,ceil(box(1)));y1=max(1,ceil(box(2)));
        x2=min(size(reference,2),floor(box(1)+box(3)));y2=min(size(reference,1),floor(box(2)+box(4)));
        if x2-x1<7||y2-y1<7,error('WPCal:ROI','Feature ROI must be at least 8 by 8 pixels.');end
        template=reference(y1:y2,x1:x2);result.ROI=[x1 y1 x2-x1+1 y2-y1+1];
        result.template=template;saveRun();
        for captureNumber=1:height(waypoints)
            w=waypoints(captureNumber,:);
            measure(frames{captureNumber},w.Target_um,w.Kind{1},w.Approach{1},w.Repeat,w.RadiusFraction);
        end
        result.fit=wpAnalyzeStageCalibration(samples,center,r);
        result.status='completed';saveRun();
        writetable(result.fit.Residuals,fullfile(folder,'measurements.csv'));
        writetable(result.fit.Returns,fullfile(folder,'directional-returns.csv'));
        if isfield(result.fit,'Settling'),writetable(result.fit.Settling,fullfile(folder,'settling.csv'));end
        clf(fig);tiledlayout(fig,1,2);
        nexttile;plot(samples.Target_um(:,1)-center(1),samples.Target_um(:,2)-center(2),'.-');axis equal;grid on;
        xlabel('Stage X offset (um)');ylabel('Stage Y offset (um)');title('Measured trajectory');
        nexttile;v=result.fit.Residual_um;idx=strcmp(samples.Kind,'return');
        plot(v(idx,1),v(idx,2),'o');axis equal;grid on;xlabel('Return X error (um)');ylabel('Return Y error (um)');title('Direction-dependent center returns');
        fprintf('\nSaved calibration: %s\nStage -> image [px/um], row-vector convention:\n',folder);
        disp(result.fit.StageToImage_px_per_um);disp(result.fit.Returns);
        fprintf('Held-out RMS: affine %.3f px; cubic %.3f px. No calibration applied.\n', ...
            result.fit.AffineCV_RMS_px,result.fit.CubicCV_RMS_px);
        set(fig,'CloseRequestFcn','closereq');
        set(findall(fig,'Style','pushbutton'),'Callback',[],'Enable','off');
    catch ME
        result.status='failed';if cancel,result.status='cancelled';end
        % Figure callbacks retain this workspace. Release hardware ownership
        % explicitly before reporting an error, rather than relying on exit.
        clear guard;
        result.error=ME.message;saveRun();
        calibrationCheckpoint(diagnosticFile,['MATLAB exception: ' ME.identifier ' ' ME.message]);
        if isgraphics(fig)
            set(fig,'CloseRequestFcn','closereq');
            set(findall(fig,'Style','pushbutton'),'Callback',[],'Enable','off');
        end
        rethrow(ME);
    end
    clear guard;
    function stopRun(~,~)
        cancel=true;
        if ~isempty(roi)&&isvalid(roi),delete(roi);end
    end
    function tf=cancelled()
        tf=cancel||~isgraphics(fig)||~isvalid(app);
        if ~tf&&isprop(app,'isCancelled'),tf=app.isCancelled;end
    end
    function check()
        if cancelled(),error('WPCal:Cancelled','Calibration stopped; stage left at last position.');end
        if si.hStackManager.framesPerSlice~=1
            error('WPCal:AcquisitionChanged','Keep one frame per slice.');
        end
        if abs(double(si.hRoiManager.scanZoomFactor)-zoom)>1e-9,error('WPCal:Zoom','Zoom changed.');end
        if ~isequal(double(si.hChannels.channelSave(:).'),channels),error('WPCal:Channels','Saved channels changed.');end
    end
    function delay(seconds)
        timer=tic;while toc(timer)<seconds,drawnow;check();pause(.02);end
    end
    function move(target)
        check();
        % During a GRAB ScanImage owns the buffered AO task. Its native
        % closeShutterBetweenSlices transition precedes sliceDone.
        calibrationCheckpoint(diagnosticFile,sprintf('Before XY move to %.6f %.6f',target));
        % No retries: a retry would contaminate the approach history.
        id=movementRequest(app,'stage',target,true);
        st=client.waitForMove(id,35,@cancelled);
        app.hStage.Position(1:2)=st.reported_xy_um(:).';
        if ~isequal(st.session,session),error('WPCal:Session','Stage reconnected during calibration.');end
        delay(o.Settle_s);
    end
    function measure(im,target,kind,approach,rep,fraction)
        if ~isequal(size(im),size(reference)),error('WPCal:Size','Image dimensions changed.');end
        [xy,score,margin]=wpTrackCalibrationFeature(im,template);
        % The peak margin tests whether the feature location is unique.  The
        % absolute normalized correlation is sensitive to illumination and
        % background changes between GRABs, so retain it as a diagnostic
        % quality threshold rather than rejecting an otherwise unique match.
        if margin<o.MinPeakMargin
            error('WPCal:Tracking','Feature tracking is ambiguous (correlation %.3f, margin %.3f). Inspect saved images; use a more unique feature or smaller travel.',score,margin);
        end
        if score<o.MinCorrelation
            warning('WPCal:TrackingQuality', ...
                'Low feature correlation (%.3f; requested %.3f), but location is unique (margin %.3f); continuing.', ...
                score,o.MinCorrelation,margin);
        end
        row=table(target,reported(captureNumber,:),xy,times(captureNumber),{kind},{approach},rep,fraction,score,margin,captureNumber, ...
            'VariableNames',{'Target_um','Reported_um','Feature_px','Time_s','Kind','Approach','Repeat','RadiusFraction','Correlation','PeakMargin','Capture'});
        samples=[samples;row];saveRun();
        imagesc(ax,im);axis(ax,'image');hold(ax,'on');plot(ax,xy(1),xy(2),'r+');hold(ax,'off');
        title(ax,sprintf('%s | %s | image %d | correlation %.2f',kind,approach,captureNumber,score));drawnow;
    end
    function saveRun()
        result.samples=samples;save(fullfile(folder,'calibration.mat'),'result');
    end
    function [frames,reported,times]=captureWaypoints()
        stack=si.hStackManager;n=height(waypoints);done=0;callbackError=[];
        reported=nan(n,2);times=nan(n,1);frames=cell(n,1);
        names={'enable','stackMode','stackDefinition','stackZStepSize','numSlices','numVolumes', ...
            'stackReturnHome','timeBetweenSlices_s','closeShutterBetweenSlices'};
        settings=cellfun(@(name)stack.(name),names,'UniformOutput',false);
        settingsGuard=onCleanup(@()restoreCalibrationStack(si,stack,names,settings));
        stack.enable=false;stack.stackMode='slow';stack.stackDefinition='uniform';
        stack.stackZStepSize=0;stack.numSlices=n;stack.numVolumes=1;
        stack.stackReturnHome=false;stack.closeShutterBetweenSlices=true;
        stack.timeBetweenSlices_s=max(o.SliceInterval_s,o.LateDelay_s);stack.enable=true;
        move(waypoints.Target_um(1,:));
        cfg=configure_grab_basename(raw,'cal-waypoints','HSI',si,'IncludeDepthMetadata',false);
        listener=addlistener(si.hUserFunctions,'sliceDone',@sliceDone);
        listenerGuard=onCleanup(@()delete(listener));
        try
            out=grab_and_save_with_metadata('HSI',si,'Config',cfg, ...
                'Metadata',struct('calibration_waypoints_um',waypoints.Target_um), ...
                'CancelFcn',@abortRequested,'IncludeDepthMetadata',false, ...
                'TimeoutSec',max(120,n*(max(o.SliceInterval_s,o.LateDelay_s)+60)));
        catch err
            clear listenerGuard;
            if ~isempty(callbackError),rethrow(callbackError);end
            rethrow(err);
        end
        clear listenerGuard;
        if ~isempty(callbackError),rethrow(callbackError);end
        if done~=n,error('WPCal:Incomplete','Completed %d of %d waypoint slices.',done,n);end
        result.lastCapture=out;result.reported_um=reported;result.sliceTimes_s=times;saveRun();
        page=0;
        for file=1:numel(out.files)
            info=imfinfo(out.files{file});
            for directory=1:numel(info)
                page=page+1;
                if mod(page-1,numel(channels))==0
                    index=floor((page-1)/numel(channels))+1;
                    if index>n,error('WPCal:Pages','More frames than waypoints.');end
                    frames{index}=double(imread(out.files{file},directory));
                end
            end
        end
        if page~=n*numel(channels),error('WPCal:Pages','Expected one frame per saved channel per waypoint.');end
        clear settingsGuard;
        function sliceDone(~,~)
            try
                check();index=double(stack.slicesDone);
                if index==0,index=n;end
                if index~=done+1,error('WPCal:Counters','Unexpected slice completion order.');end
                wpAssertStageAt(app,waypoints.Target_um(index,:));
                st=client.waitForFresh(10,@cancelled);
                if ~isequal(st.session,session),error('WPCal:Session','Stage session changed.');end
                reported(index,:)=st.reported_xy_um(:).';times(index)=toc(tstart);done=index;
                if index<n && any(waypoints.Target_um(index+1,:)~=waypoints.Target_um(index,:))
                    move(waypoints.Target_um(index+1,:));
                end
            catch err
                callbackError=err;try si.abort();catch,end
            end
        end
        function tf=abortRequested()
            tf=cancelled()||~isempty(callbackError);
        end
    end
end
function calibrationCheckpoint(file,message,reset)
    mode='a';if nargin>2&&reset,mode='w';end
    fid=fopen(file,mode);
    if fid<0,error('WPCal:DiagnosticLog','Cannot open diagnostic log: %s',file);end
    fprintf(fid,'%s | %s\n',char(datetime('now','Format','yyyy-MM-dd HH:mm:ss.SSS')),message);
    fclose(fid); % Flush each checkpoint before the next native hardware call.
end
function restoreCalibrationStack(si,stack,names,settings)
    try
        if ~strcmpi(si.acqState,'idle'),si.abort();end
        stack.enable=false;
        for k=2:numel(names),stack.(names{k})=settings{k};end
        stack.enable=settings{1};
    catch err
        warning('WPCal:Restore','Stack settings restoration failed: %s',err.message);
    end
end
function restoreCalibration(si,client,app,old)
    try if ~strcmpi(si.acqState,'idle'),si.abort();end;catch,end
    try
        if client.Latest.moving||~isempty(client.Latest.active_id),client.stop();end
    catch
        try client.stop();catch,end
    end
    try
        si.hChannels.loggingEnable=old.logging;si.hScan2D.logFilePath=old.path;
        si.hScan2D.logFileStem=old.stem;
    catch err
        warning('WPCal:Restore','Settings restoration incomplete: %s',err.message);
    end
    if isvalid(app),setappdata(app.UIFigure,'WPStageScanActive',false);end
end
