function result = wpRunChannelPlan(app,plan,cancelled,progress,withinWorkflow,activeWaveform)
    if nargin<5,withinWorkflow=false;end
    if nargin<6,activeWaveform=[];end
% Real hardware adapter; called only by the explicit Start ablation action.
    if ~strcmpi(app.hSI.acqState,'idle'), error('WPChannel:Busy','ScanImage must be idle.'); end
    if isfield(plan.Config,'Zoom')
        [ablationFOV,ablationZoom]=wpAblationFOV(plan.Config.Zoom);
    else
        [ablationFOV,ablationZoom]=wpAblationFOV();
    end
    if plan.Config.FOV_um>ablationFOV+1e-8
        error('WPChannel:FOV','Preview again using the calibrated zoom-%g ablation field.',ablationZoom);
    end
    previousLock=isequal(getappdata(app.UIFigure,'WPStageScanActive'),true);
    if previousLock && ~withinWorkflow, error('WPChannel:Busy','A WP scan is already active.'); end
    client=wpGetStageClient(app);client.waitForFresh(10,cancelled); client.assertReady();
    if ~client.Latest.motion_enabled, error('WPChannel:ReadOnly','Stage service motion is disabled.'); end
    bounds=client.Latest.software_bounds_um;
    wpCheckChannelBounds(plan,bounds);
    beam=app.hSI.hScan2D.hBeams{1}; [hx,hy]=galvos(app);
    synced=isprop(beam,'hAOControl') && ~isempty(beam.hAOControl) && ...
        strcmp(beam.hAOControl.deviceName,hx.hAOControl.deviceName);
    if ~synced && ~plan.Config.AllowUnsyncedBeam
        error('WPChannel:BeamTiming','Beam and XY use different AO devices. Enable legacy software beam timing explicitly or configure synchronized beam AO. No movement was issued.');
    end
    zNow=wpGetTrackedZ(app);
    motors=app.hSI.hMotors;
    rapidZ=[];
    if isprop(motors,'hMotorXYZ')&&isa(motors.hMotorXYZ{3},'waypointz.Scientifica')
        rapidZ=motors.hMotorXYZ{3};
    end
    allZ=[plan.Tiles.Z];
    if any(abs(allZ-zNow)>=800), error('WPChannel:ZGuard','Channel Z range exceeds the existing 800 um move guard.'); end
    ctx=wpEnsureDailyExperimentFolder('Create',true);
    logDir=fullfile(ctx.dayDir,'log'); if ~isfolder(logDir), mkdir(logDir); end
    contour=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
    fromDesign=isfield(plan,'DesignObject')||isfield(plan,'DesignObjects');
    prefix='channel-';
    if contour,prefix='design-contour-';elseif fromDesign,prefix='design-volume-';end
    file=fullfile(logDir,[prefix char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '.jsonl']);
    result=wpNewChannelRunRecord(plan);
    result.logFile=file;
    result.ZPositionSource='Zeroed ScanImage samplePosition(3) at beam start';
    result.timing=struct('operation',{},'z_um',{},'seconds',{},'waveform_s',{},'time',{});
    result.exposureZ=struct('target_um',{},'cached_um',{},'moving',{},'time',{});
    model=[];layerZ=[];dispatchStarted=[];runTask=[];
    events={};
    logStream=System.IO.FileStream(file,System.IO.FileMode.CreateNew, ...
        System.IO.FileAccess.Write,System.IO.FileShare.Read,int32(1),true);
    logGuard=onCleanup(@()logStream.Dispose()); %#ok<NASGU>
    logWrite=[];
    preposition=~synced&&(contour||fromDesign);
    lead=.002;tail=.002;
    if preposition,lead=0;tail=0;end
    samplePeriod=1e-5;
    if isfield(plan.Config,'Dwell_s'),samplePeriod=plan.Config.Dwell_s;end
    beamOptions={'BeamHandle',beam,'PowerFrac',plan.Config.Power_pct/100, ...
        'AllowUnsyncedBeam',plan.Config.AllowUnsyncedBeam,'PrepositionSoftwareBeam',preposition};
    if isfield(plan.Config,'ScanSpeed_mm_s')
        beamOptions=[beamOptions {'ScanSpeed_mm_s',plan.Config.ScanSpeed_mm_s}];
    end
    preparationOptions={'BeamWaistDiameter_um',plan.Config.BeamWaist_um,'OverlapFraction',plan.Config.BeamOverlap, ...
        'LeadIn_s',lead,'TailOut_s',tail,'OptimizeAO',~preposition};
    if isfield(plan.Config,'XYResolution_um')
        preparationOptions=[preparationOptions {'RasterSpacing_um',plan.Config.XYResolution_um}];
    end
    setappdata(app.UIFigure,'WPStageScanActive',true);
    guard=onCleanup(@()finishChannel(app,beam,previousLock));
    try
        snapshot=struct('Kind','Scan plan','Plan',plan,'AppSettings',app.Settings, ...
            'StageState',client.Latest,'InitialZ_um',zNow,'SoftwareBounds_um',bounds, ...
            'PlaybackSettings',struct('LeadIn_s',lead,'TailOut_s',tail, ...
                'OptimizeAO',~preposition,'PrepositionSoftwareBeam',preposition, ...
                'SynchronizedBeamAO',synced,'PowerFrac',plan.Config.Power_pct/100), ...
            'Hardware',struct('XScannerClass',class(hx),'YScannerClass',class(hy), ...
                'BeamClass',class(beam),'XTravelRange_deg',hx.travelRange, ...
                'YTravelRange_deg',hy.travelRange, ...
                'XDevice',hx.hAOControl.deviceName,'XChannel',hx.hAOControl.channelID, ...
                'YDevice',hy.hAOControl.deviceName,'YChannel',hy.hAOControl.channelID), ...
            'MATLABVersion',version,'Computer',computer);
        if isfield(plan.Config,'ScanSpeed_mm_s')
            snapshot.DTI500nm_ms=.5/plan.Config.ScanSpeed_mm_s;
        end
        result.parameterFiles=wpSaveScanSnapshot(snapshot,[prefix 'parameters']);
        logEvent('run_started',struct('tiles',numel(plan.Tiles),'segments',plan.Segments, ...
            'parameterFiles',result.parameterFiles));
        finishLog();
        blank();
        started=tic;
        prepared=prepareLayers();
        recordTiming('prepare_all_waveforms',started,NaN);
        snapshot.PreparedLayers=prepared;
        snapshot.CalibrationModel=model;
        snapshot.ParameterFiles=result.parameterFiles;
        result.playbackFiles=wpSaveScanSnapshot(snapshot,[prefix 'playback']);
        logEvent('playback_prepared',struct('playbackFiles',result.playbackFiles));
        finishLog();
        if ~strcmpi(app.hSI.acqState,'idle'),error('WPChannel:Busy','ScanImage must be idle.');end
        if ~synced
            firstTile=find(~cellfun(@isempty,prepared),1);
            runTask=WPChannelDaqTask(hx,hy,prepared{firstTile}{1}.waveforms{1});
            taskGuard=onCleanup(@()runTask.close()); %#ok<NASGU>
            timings=fieldnames(runTask.SetupTiming);
            for i=1:numel(timings)
                appendTiming([timings{i} '_once'],runTask.SetupTiming.(timings{i}),NaN);
            end
        end
        saveRecord();
        ops=struct('blank',@blank,'moveXY',@moveXY,'moveZ',@moveZ, ...
            'assertXY',@assertXY,'expose',@expose,'pause',@pauseAtBoundary);
        ops.prepared=prepared;
        if ~isempty(activeWaveform),ops.activeWaveform=activeWaveform;end
        if ~strcmpi(app.hSI.acqState,'idle'),error('WPChannel:Busy','ScanImage must be idle.');end
        result.run=wpExecuteChannelPlan(plan,ops,cancelled,@report);
    catch ME
        closeRunTask();
        if strcmp(result.status,'prepared'),result.status='failed';end
        result.error=struct('identifier',ME.identifier,'message',ME.message);
        if ~isempty(rapidZ)&&~isempty(rapidZ.errorMsg)
            result.error.z_fault=char(rapidZ.errorMsg);
        end
        logEvent('run_failed',result.error);
        try finishLog();catch logError,warning('WPChannel:Log','%s',logError.message);end
        rethrow(ME);
    end
    closeRunTask();
    result.status='completed'; result.finished=datetime('now');
    logEvent('run_completed',result.run);finishLog();
    function blank()
        started=tic;
        beam.setPowerFraction(0);
        recordTiming('blank_beam',started,NaN);
    end
    function assertXY(xy)
        started=tic;
        wpAssertStageAt(app,xy);
        recordTiming('verify_xy',started,NaN);
    end
    function pauseAtBoundary()
        started=tic;
        wpChannelPause(app,cancelled,true);
        recordTiming('boundary_callbacks',started,NaN);
    end
    function moveXY(xy)
        layerZ=[];
        started=tic;
        [~,id]=wpMoveStageRecover(app,xy,cancelled);
        recordTiming('move_xy',started,NaN);
        app.hStage.Position(1:2)=client.Latest.reported_xy_um(:).';
        result.xyMoves(end+1)=struct('target_um',xy,'reported_um',app.hStage.Position(1:2), ...
            'session',client.Latest.session,'moveId',id,'time',datetime('now'));
        logEvent('xy_arrived',result.xyMoves(end));
    end
    function moveZ(z)
        dispatchStarted=tic;
        layerZ=z;
        if ~isempty(rapidZ)&&ismethod(motors,'moveSampleNoQuery')
            motors.moveSampleNoQuery([NaN NaN z],true);
        else
            motors.moveSample([NaN NaN z],true);
        end
        recordTiming('z_async_dispatch',dispatchStarted,NaN);
        result.zMoves(end+1)=struct('target_um',z,'reported_um',NaN,'time',datetime('now'));
        logEvent('z_dispatched',result.zMoves(end));
    end
    function recordBeforeExposure(setupStarted)
        if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled before exposure.');end
        if ~strcmpi(app.hSI.acqState,'idle'),error('WPChannel:Busy','ScanImage must be idle before exposure.');end
        if ~isempty(rapidZ)
            started=tic;
            rapidZ.moveWaitForFinish(11);
            z=wpGetTrackedZ(app);
            recordTiming('z_wait_for_verified_arrival',started,NaN);
            logEvent('z_arrived',struct('target_um',layerZ,'reported_um',z));
            moving=false;
        else
            moving=motors.moveInProgress;
            if motors.errorTf,error('WPChannel:ZFault','ScanImage reports a motor fault.');end
        end
        if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled before exposure.');end
        if ~strcmpi(app.hSI.acqState,'idle'),error('WPChannel:Busy','ScanImage must be idle before exposure.');end
        sample=motors.samplePosition;
        result.exposureZ(end+1)=struct('target_um',layerZ,'cached_um',sample(3), ...
            'moving',moving,'time',datetime('now'));
        logEvent('beam_start_z',result.exposureZ(end));
        if ~moving&&isfinite(sample(3))
            app.hStage.Position(3)=sample(3);
            result.zMoves(end).reported_um=sample(3);
        end
        recordTiming('z_dispatch_to_beam_enable',dispatchStarted,NaN);
        recordTiming('galvo_setup_to_beam_enable',setupStarted,NaN);
    end
    function layers=prepareLayers()
        layers=cell(size(plan.Tiles));
        for t=1:numel(plan.Tiles)
            tile=plan.Tiles(t);
            layers{t}=cell(size(tile.Z));
            previousPaths={};
            for zi=1:numel(tile.Z)
                progress(struct('status','Preparing waveforms','tile',t,'layer',zi, ...
                    'completedStrokes',0,'completedSegments',0));
                if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled before ablation waveform preparation finished.');end
                [paths,counts]=wpChannelLayerPaths(tile,zi,contour);
                if zi>1&&isequal(paths,previousPaths)
                    layers{t}{zi}=struct('waveforms',{layers{t}{zi-1}.waveforms},'counts',counts);
                    continue;
                end
                previousPaths=paths;
                waveforms=cell(size(paths));
                for i=1:numel(paths)
                    seg=paths{i};
                    if any(~isfinite(seg) | abs(seg)>ablationFOV/2-5+1e-6,'all')
                        error('WPChannel:FOV','An exposure path exceeds the usable zoom-%g ablation field.',ablationZoom);
                    end
                    scanXY=wpStageLocalToScanXY(seg);
                    [waveforms{i},model]=playPreexistingPathSIStyle(hx,hy,scanXY(:,1),scanXY(:,2),samplePeriod, ...
                        beamOptions{:},preparationOptions{:},'Model',model,'PrepareOnly',true);
                end
                layers{t}{zi}=struct('waveforms',{waveforms},'counts',counts);
            end
        end
    end
    function expose(waveform)
        playbackTime=datetime('now');
        started=tic;
        stats=playPreexistingPathSIStyle(hx,hy,[],[],samplePeriod,beamOptions{:}, ...
            'PreparedWaveform',waveform,'RunTask',runTask, ...
            'BeforeExposure',@()recordBeforeExposure(started));
        elapsed=toc(started);
        logEvent('playback_statistics',stats);
        for entry=stats.setupTiming
            appendTiming(entry.operation,entry.seconds,NaN,playbackTime+seconds(entry.ended_s));
        end
        for entry=stats.driverTiming
            appendTiming(entry.operation,entry.seconds,NaN);
            events{end}.calls=entry.calls;
            events{end}.profiled=true;
        end
        if ~ismember(stats.driverProfileStatus,{'collected','disabled'})
            logEvent('daq_setup_profile_unavailable',struct('reason',stats.driverProfileStatus,'z_um',layerZ));
        end
        if preposition
            appendTiming('legacy_beam_off_positioning',stats.positioning_s,stats.positioningWaveform_s);
        end
        if ~synced,appendTiming('software_beam_enable',stats.beamEnable_s,NaN);end
        appendTiming('daq_exposure_upload',stats.upload_s,NaN);
        appendTiming('daq_exposure_start_and_wait',stats.elapsed_s,stats.duration_s);
        appendTiming('exposure_playback',elapsed-stats.positioning_s,stats.duration_s);
    end
    function closeRunTask()
        if isempty(runTask),return;end
        started=tic;
        runTask.close();
        recordTiming('galvo_close_and_restore_ao_once',started,NaN);
    end
    function report(r)
        result.progress=r; result.status=r.status;logEvent('progress',r);saveRecord();
        started=tic;
        progress(r); drawnow;
        recordTiming('progress_callbacks',started,NaN);
    end
    function saveRecord()
        if ~isempty(logWrite)&&~logWrite.IsCompleted,return;end
        waitForLogWrite();
        started=tic;
        lines=cellfun(@jsonencode,events,'UniformOutput',false);
        payload=unicode2native([strjoin(lines,newline) newline],'UTF-8');
        logWrite=logStream.WriteAsync(payload,int32(0),int32(numel(payload)));
        events={};
        recordTiming('queue_run_log',started,NaN);
    end
    function waitForLogWrite()
        if isempty(logWrite),return;end
        write=logWrite;
        logWrite=[];
        waiter=write.GetAwaiter();
        waiter.GetResult();
    end
    function finishLog()
        waitForLogWrite();
        saveRecord();
        waitForLogWrite();
        logStream.Flush();
        if isfield(result,'parameterFiles')
            recordFile=[result.parameterFiles.mat(1:end-4) '-result.mat'];
            save(recordFile,'result','-v7.3');
        end
    end
    function recordTiming(operation,started,waveform)
        appendTiming(operation,toc(started),waveform);
    end
    function appendTiming(operation,elapsed,waveform,time)
        if nargin<4,time=datetime('now');end
        entry=struct('operation',operation,'z_um',layerZ,'seconds',elapsed,'waveform_s',waveform,'time',time);
        result.timing(end+1)=entry;
        events{end+1}=rmfield(entry,'time');
        events{end}.time=timestamp(time);
    end
    function logEvent(operation,details)
        if isfield(details,'time'),details=rmfield(details,'time');end
        events{end+1}=struct('operation',operation,'time',timestamp(datetime('now')),'details',details);
    end
    function label=timestamp(time)
        time.Format="yyyy-MM-dd'T'HH:mm:ss.SSS";
        label=char(time);
    end
end
function finishChannel(app,beam,previousLock)
    try beam.setPowerFraction(0); catch ME, warning('WPChannel:Blanking','Beam blanking failed: %s',ME.message); end
    if isvalid(app), setappdata(app.UIFigure,'WPStageScanActive',previousLock); end
end
function [hx,hy]=galvos(app)
    hx=[];hy=[];resources=app.hSI.hResourceStore.hResources;
    for k=1:numel(resources)
        r=resources{k}; if isempty(r)||~isobject(r)||~isprop(r,'name'), continue; end
        name=lower(string(r.name));
        if contains(name,'x galvo'), hx=r; elseif contains(name,'y galvo'), hy=r; end
    end
    if isempty(hx)||isempty(hy), error('WPChannel:Galvos','Named X/Y galvo resources are required.'); end
end
