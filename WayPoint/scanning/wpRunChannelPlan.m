function result = wpRunChannelPlan(app,plan,cancelled,progress,withinWorkflow,activeWaveform)
    if nargin<5,withinWorkflow=false;end
    if nargin<6,activeWaveform=[];end
    plan=wpEnableContinuousPlan(plan);
    saveScanFiles=getpref('WayPointDesign','SaveScanFiles',false);
    lastProgress=struct('tile',0,'layer',0,'completedStrokes',0,'completedSegments',0);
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
    guide=wpGuideForPlan(app,plan);
    zPolicy=wpCheckGuideZ(app,plan,zNow,guide);
    guided=isstruct(guide)&&isfield(guide,'Folder');
    journal=[];resume=[];
    if guided
        assert(isfield(plan,'DesignObject')&&strcmp(wpStrokeKey([plan.DesignObject.Points(:);double(plan.DesignObject.Faces(:))]),guide.MeshDigest), ...
            'WPScan:JobChanged','Mesh placement or geometry changed since arming.');
        assert(isequaln(wpObjectiveProfile(),guide.Objective)&&plan.Config.FOV_um==guide.FOV_um&&plan.Config.Zoom==guide.Zoom, ...
            'WPScan:JobChanged','Objective, calibration, zoom or field changed since arming.');
        assert(isequaln(plan.Config.ScanSpeed_mm_s,guide.Recipe.ScanSpeed_mm_s)&& ...
            plan.Config.Power_pct==guide.Recipe.Power_pct&&plan.Config.XYResolution_um==guide.Recipe.XYResolution_um&& ...
            plan.Config.ZStep_um==guide.Recipe.ZStep_um,'WPScan:JobChanged','Recipe changed since the guided job was armed.');
        journal=WPScanJournal(guide.Folder);journalGuard=onCleanup(@()journal.close()); %#ok<NASGU>
        assert(~strcmp(journal.State.Phase,'Completed'),'WPScan:AlreadyComplete','This guided job is already complete; refusing to repeat exposures.');
        resume=journal.resumePoint();
        contextFile=fullfile(guide.Folder,'context.mat');
        if isfile(contextFile)
            previous=load(contextFile,'context');
            assert(isequaln(previous.context.Plan.Config,plan.Config),'WPScan:JobChanged','Resume configuration differs from the prepared run.');
            assert(strcmp(previous.context.XDevice,hx.hAOControl.deviceName)&&previous.context.XChannel==hx.hAOControl.channelID&& ...
                strcmp(previous.context.YDevice,hy.hAOControl.deviceName)&&previous.context.YChannel==hy.hAOControl.channelID, ...
                'WPScan:JobChanged','Scanner outputs differ from the prepared run.');
        end
        signature=wpGuidedPrepSignature(plan,hx,hy,beam,synced);
        signatureFile=fullfile(guide.Folder,'preparation-signature.mat');
        if isfile(signatureFile)
            savedSignature=load(signatureFile,'signature');
            assert(isequaln(savedSignature.signature,signature),'WPScan:JobChanged','Calibration, outputs or waveform-generation code changed; cached waveforms cannot be reused.');
        else
            save(signatureFile,'signature','-v7');
        end
        journal.progress('Preparing','Preparing/reusing exact waveforms on disk; no exposure started.');
    end
    previousMaxZStep=motors.maxZStep;
    if ~isempty(zPolicy)
        motors.maxZStep=max(previousMaxZStep,4000);
        zStepGuard=onCleanup(@()restoreZStep(motors,previousMaxZStep)); %#ok<NASGU>
    end
    contour=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
    fromDesign=isfield(plan,'DesignObject')||isfield(plan,'DesignObjects');
    prefix='channel-';
    if contour,prefix='design-contour-';elseif fromDesign,prefix='design-volume-';end
    file='';logStream=[];
    if saveScanFiles
        ctx=wpEnsureDailyExperimentFolder('Create',true);
        logDir=fullfile(ctx.dayDir,'log');if ~isfolder(logDir),mkdir(logDir);end
        file=fullfile(logDir,[prefix char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '.jsonl']);
        logStream=System.IO.FileStream(file,System.IO.FileMode.CreateNew, ...
            System.IO.FileAccess.Write,System.IO.FileShare.Read,int32(1),true);
        logGuard=onCleanup(@()logStream.Dispose()); %#ok<NASGU>
    end
    result=wpNewChannelRunRecord(plan);
    result.logFile=file;
    result.ZPositionSource='Zeroed ScanImage samplePosition(3) at beam start';
    result.timing=struct('operation',{},'z_um',{},'seconds',{},'waveform_s',{},'time',{});
    result.exposureZ=struct('target_um',{},'cached_um',{},'moving',{},'time',{});
    model=[];layerZ=[];dispatchStarted=[];runTask=[];currentExposure=[];
    events={};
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
    optimizeAO=~preposition&&~(isfield(plan.Config,'ContinuousFill')&&plan.Config.ContinuousFill);
    preparationOptions={'BeamWaistDiameter_um',plan.Config.BeamWaist_um,'OverlapFraction',plan.Config.BeamOverlap, ...
        'LeadIn_s',lead,'TailOut_s',tail,'OptimizeAO',optimizeAO};
    if isfield(plan.Config,'XYResolution_um')
        preparationOptions=[preparationOptions {'RasterSpacing_um',plan.Config.XYResolution_um}];
    end
    if guided
        waveformStore=WPPreparedWaveformStore(true,fullfile(guide.Folder,'waveforms'));
    elseif ~synced&&~optimizeAO
        signature=wpWaveformCacheSignature(plan,hx,hy,beam,synced, ...
            struct('Preparation',{preparationOptions},'SamplePeriod',samplePeriod,'Preposition',preposition));
        digest=wpStrokeKey(double(unicode2native(jsonencode(signature),'UTF-8')).');
        root=fileparts(fileparts(mfilename('fullpath')));
        folder=fullfile(root,'build','scan-cache','prepared-v2',digest);
        waveformStore=WPPackedWaveformStore(true,folder);
    else
        waveformStore=WPPackedWaveformStore(saveScanFiles);
    end
    waveformGuard=onCleanup(@()waveformStore.close()); %#ok<NASGU>
    waveformPreparer=WPWaveformPreparer(hx,hy,samplePeriod,[beamOptions preparationOptions]);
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
        result.parameterFiles=[];result.playbackFiles=[];
        if saveScanFiles
            preparationStatus('Saving scan parameters');
            result.parameterFiles=wpSaveScanSnapshot(snapshot,[prefix 'parameters']);
        end
        logEvent('run_started',struct('tiles',numel(plan.Tiles),'segments',plan.Segments, ...
            'parameterFiles',result.parameterFiles));
        finishLog();
        blank();
        if isfield(plan,'SlicerStatistics')&&isfield(plan.SlicerStatistics,'unique_exposure_samples')
            samples=double(plan.SlicerStatistics.unique_exposure_samples);
            uniqueCount=double(plan.SlicerStatistics.unique_strokes);
            fs=1/samplePeriod;
            if isfield(plan.Config,'ScanSpeed_mm_s'),fs=1000*plan.Config.ScanSpeed_mm_s/plan.Sampling_um;end
            estimateBytes=1.25*(samples*8*(2+synced)+uniqueCount*(8192+8*(2+synced)*(lead+tail+.002)*fs));
            drive=System.IO.DriveInfo(System.IO.Path.GetPathRoot(waveformStore.Folder));
            assert(double(drive.AvailableFreeSpace)>estimateBytes+1024^3,'WPScan:DiskFull', ...
                'Prepared waveform cache needs approximately %.2f GB plus 1 GB free margin. No movement or exposure was started.',estimateBytes/1024^3);
            fprintf('[WP preparation] %d distinct stroke geometries; estimated waveform cache %.2f GB.\n',uniqueCount,estimateBytes/1024^3);
        end
        started=tic;
        prepared=prepareLayers();
        firstReference=[];
        for ti=1:numel(prepared)
            for zi=1:numel(prepared{ti})
                if ~isempty(prepared{ti}{zi}.waveforms)
                    firstReference=prepared{ti}{zi}.waveforms{1};break;
                end
            end
            if ~isempty(firstReference),break;end
        end
        assert(~isempty(firstReference),'WPScan:Empty','No scan paths remain after removing paths shorter than 0.2 um.');
        if isa(waveformStore,'WPPackedWaveformStore'),waveformStore.finish();end
        if guided
            context=struct('Plan',plan,'Prepared',{prepared},'Guide',guide,'Objective',wpObjectiveProfile(), ...
                'XDevice',hx.hAOControl.deviceName,'XChannel',hx.hAOControl.channelID, ...
                'YDevice',hy.hAOControl.deviceName,'YChannel',hy.hAOControl.channelID);
            save(fullfile(guide.Folder,'context.mat'),'context','-v7.3');
            journal.progress('Ready','All waveform files prepared; hardware playback setup next.');
        end
        result.preparation=struct('UniqueWaveforms',waveformStore.Count,'CacheBytes',waveformStore.Bytes,'CacheFolder',waveformStore.Folder);
        fprintf('[WP preparation] %d distinct waveforms prepared on disk (%.3f GB); playback not started.\n',waveformStore.Count,waveformStore.Bytes/1024^3);
        recordTiming('prepare_all_waveforms',started,NaN);
        snapshot.PreparedLayers=prepared;
        snapshot.CalibrationModel=model;
        snapshot.ParameterFiles=result.parameterFiles;
        if saveScanFiles
            preparationStatus('Saving exact playback waveforms');
            result.playbackFiles=wpSaveScanSnapshot(snapshot,[prefix 'playback']);
        end
        preparationStatus('Configuring playback hardware');
        logEvent('playback_prepared',struct('playbackFiles',result.playbackFiles));
        finishLog();
        if ~strcmpi(app.hSI.acqState,'idle'),error('WPChannel:Busy','ScanImage must be idle.');end
        if ~synced
            firstWaveform=wpLoadPreparedWaveform(firstReference);
            runTask=WPChannelDaqTask(hx,hy,firstWaveform);clear firstWaveform;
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
        ops.exposureRecord=@setExposureRecord;
        if guided,ops.checkpoint=@(event,record)journal.checkpoint(event,record);ops.resume=resume;ops.checkpointAtHardware=true;end
        if ~isempty(activeWaveform),ops.activeWaveform=activeWaveform;end
        if ~strcmpi(app.hSI.acqState,'idle'),error('WPChannel:Busy','ScanImage must be idle.');end
        initialStrokes=0;initialSegments=0;
        if ~isempty(resume),initialStrokes=resume.completedStrokes;initialSegments=resume.completedSegments;end
        progress(struct('status','Playback ready','tile',0,'layer',0,'completedStrokes',initialStrokes,'completedSegments',initialSegments));
        result.run=wpExecuteChannelPlan(plan,ops,cancelled,@report);
    catch ME
        closeRunTask();
        if strcmp(result.status,'prepared'),result.status='failed';end
        result.error=struct('identifier',ME.identifier,'message',ME.message);
        if guided,journal.progress('Failed',ME.message);end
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
    function preparationStatus(message)
        if guided,journal.progress('Preparing',message);end
        progress(struct('status','Preparing snapshot','message',message, ...
            'tile',0,'layer',0,'completedStrokes',0,'completedSegments',0));
        fprintf('[WP preparation] %s\n',message);
        drawnow limitrate nocallbacks;
        if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled before playback started.');end
    end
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
        heartbeatFolder='';
        if guided
            heartbeatFolder=guide.Folder;
            if isfield(guide,'SupervisorFolder'),heartbeatFolder=guide.SupervisorFolder;end
        end
        if guided&&~wpGuideHeartbeatFresh(heartbeatFolder)
            journal.progress('Paused for supervision','Beam blanked; waiting for the supervisor heartbeat.');
            pauseStateChanged('Paused');
            while ~wpGuideHeartbeatFresh(heartbeatFolder)
                if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled while waiting for supervision.');end
                pause(.25);
            end
            journal.progress('Running','Supervision restored at a blanked boundary.');pauseStateChanged('Resuming');
        end
        wpChannelPause(app,cancelled,true,@pauseStateChanged);
        recordTiming('boundary_callbacks',started,NaN);
    end
    function pauseStateChanged(status)
        update=lastProgress;update.status=status;progress(update);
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
        assert(~moving&&isfinite(sample(3))&&abs(sample(3)-layerZ)<=.1,'WPChannel:ZReadback','Z arrival does not match the exposure plane.');
        if ~isempty(zPolicy)
            assert(isequal(motors.hCSSampleRelative.toParentAffine,zPolicy.SampleFrame),'WPChannel:ZGuard','Sample coordinate frame changed during the run.');
        end
        wpAssertStageAt(app,plan.Tiles(currentExposure.tile).XY);
        result.exposureZ(end+1)=struct('target_um',layerZ,'cached_um',sample(3), ...
            'moving',moving,'time',datetime('now'));
        logEvent('beam_start_z',result.exposureZ(end));
        if ~moving&&isfinite(sample(3))
            app.hStage.Position(3)=sample(3);
            result.zMoves(end).reported_um=sample(3);
        end
        recordTiming('z_dispatch_to_beam_enable',dispatchStarted,NaN);
        recordTiming('galvo_setup_to_beam_enable',setupStarted,NaN);
        if guided,journal.checkpoint('exposure_started',currentExposure);end
    end
    function setExposureRecord(record),currentExposure=record;end
    function layers=prepareLayers()
        layers=cell(size(plan.Tiles));
        lastReport=tic;
        for t=1:numel(plan.Tiles)
            tile=plan.Tiles(t);
            layers{t}=cell(size(tile.Z));
            previousPaths={};
            previousSpeeds={};
            for zi=1:numel(tile.Z)
                if (t==1&&zi==1)||toc(lastReport)>=.2||(t==numel(plan.Tiles)&&zi==numel(tile.Z))
                    if guided,journal.progress('Preparing',sprintf('Field %d/%d, Z %d/%d; %d waveforms cached, %.3f GB',t,numel(plan.Tiles),zi,numel(tile.Z),waveformStore.Count,waveformStore.Bytes/1e9));end
                    progress(struct('status','Preparing waveforms','tile',t,'layer',zi, ...
                        'completedStrokes',0,'completedSegments',0));
                    drawnow limitrate;lastReport=tic;
                end
                if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled before ablation waveform preparation finished.');end
                [paths,counts,~,pathKeys,edgeSpeeds]=wpChannelLayerPaths(tile,zi,contour);
                if zi>1&&isequal(paths,previousPaths)&&isequal(edgeSpeeds,previousSpeeds)
                    layers{t}{zi}=struct('waveforms',{layers{t}{zi-1}.waveforms},'counts',counts);
                    continue;
                end
                previousPaths=paths;
                previousSpeeds=edgeSpeeds;
                waveforms=cell(size(paths));
                for i=1:numel(paths)
                    seg=paths{i};
                    fieldHalf=min(ablationFOV,plan.Config.FOV_um)/2;
                    if any(~isfinite(seg) | abs(seg)>fieldHalf+1e-6,'all')
                        error('WPChannel:FOV', ...
                            'Tile %d, layer %d, stroke %d exceeds the zoom-%g ablation field (allowed +/-%.3f um; path maximum %.3f um).', ...
                            t,zi,i,ablationZoom,fieldHalf,max(abs(seg),[],'all'));
                    end
                    if isempty(pathKeys),key=wpStrokeKey(seg);else,key=char(pathKeys{i});end
                    if ~isempty(edgeSpeeds),key=[key wpStrokeKey([edgeSpeeds{i} zeros(size(edgeSpeeds{i}))])];end
                    [waveforms{i},found]=waveformStore.lookup(key);
                    if ~found
                        scanXY=wpStageLocalToScanXY(seg);
                        speeds=[];if ~isempty(edgeSpeeds),speeds=edgeSpeeds{i};end
                        [waveform,model]=waveformPreparer.prepare(scanXY,speeds);
                        waveforms{i}=waveformStore.put(key,waveform);clear waveform;
                    end
                end
                layers{t}{zi}=struct('waveforms',{waveforms},'counts',counts);
            end
        end
    end
    function expose(waveform)
        waveform=wpLoadPreparedWaveform(waveform);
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
        lastProgress=r;
        result.progress=r; result.status=r.status;logEvent('progress',r);saveRecord();
        started=tic;
        progress(r); drawnow;
        recordTiming('progress_callbacks',started,NaN);
    end
    function saveRecord()
        if ~saveScanFiles,return;end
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
        if ~saveScanFiles,return;end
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
        if ~saveScanFiles,return;end
        events{end+1}=rmfield(entry,'time');
        events{end}.time=timestamp(time);
    end
    function logEvent(operation,details)
        if ~saveScanFiles,return;end
        if isfield(details,'time'),details=rmfield(details,'time');end
        events{end+1}=struct('operation',operation,'time',timestamp(datetime('now')),'details',details);
    end
    function label=timestamp(time)
        time.Format="yyyy-MM-dd'T'HH:mm:ss.SSS";
        label=char(time);
    end
end
function restoreZStep(motors,value)
    if isvalid(motors),motors.maxZStep=value;end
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
