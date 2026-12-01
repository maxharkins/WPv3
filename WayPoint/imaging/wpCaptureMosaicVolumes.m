function [captures,trace]=wpCaptureMosaicVolumes(app,plan,mosaic,tiles,phase,raw,stem,cancelled,progress)
% One native slow-Z GRAB, one volume per XY tile. Never uses Fast Z.
    si=app.hSI;stack=si.hStackManager;client=wpGetStageClient(app);
    if ~isprop(stack,'wpMosaicContinuationSupported')
        error('WPImaging:ContinuationHook','Asynchronous mosaics require the WP slow-Z continuation hook. Run tools/install_mosaic_continuation.ps1 against the active ScanImage StackManager.m, then restart MATLAB.');
    end
    zs=mosaic.Z{tiles(1)}(:);nZ=numel(zs);nV=numel(tiles);fps=double(stack.framesPerSlice);
    preserveZ=isfield(plan.Config,'PreserveZ')&&plan.Config.PreserveZ;
    if preserveZ
        if ~isprop(stack,'wpMosaicFixedZSupported')||nZ~=1||abs(wpGetTrackedZ(app)-zs(1))>.01
            error('WPImaging:PreserveZ','Fixed-Z acquisition requires the fixed-Z hook and one plane at the unchanged current Z.');
        end
    end
    if ~isfinite(fps)||fps<1,error('WPImaging:Frames','Finite frames per slice required.');end
    stack.enable=false;stack.stackMode='slow';stack.stackActuator='motor';
    stack.closeShutterBetweenSlices=true;
    stack.stackDefinition='arbitrary';stack.arbitraryZs=zs;stack.numSlices=nZ;stack.numVolumes=nV;stack.enable=true;
    expectedZ=repelem(zs,fps);expectedZ=expectedZ(:);
    if numel(stack.zs)~=nZ*fps || any(abs(stack.zs(:)-expectedZ)>.01)
        error('WPImaging:Stack','ScanImage did not accept the requested zeroed sample-Z series.');
    end
    beam=si.hScan2D.hBeams{1};positions=cell(nV,nZ);callbackError=[];
    pendingMove='';pendingTarget=[];lastCheckedMove='';updates={};
    lastProgress=tic;framePeriod=1;
    try framePeriod=double(si.hRoiManager.scanFramePeriod);catch,end
    sliceTimeout=max(60,fps*framePeriod*3+10);
    trace=struct('mode','native_slow_Z_volumes','volumes',nV,'slices',nZ,'positions',{{}},'recoveries',0);
    beam.setPowerFraction(0);wpMoveStageRecover(app,mosaic.XY(tiles(1),:),cancelled);
    if ~preserveZ,wpMoveTrackedZ(app,zs(1));end
    if ~preserveZ,wpChannelPause(app,cancelled);end
    extra=struct('channel_run_id',plan.Config.RunId,'phase',phase,'channel_endpoints_um',[plan.A;plan.B], ...
        'channel_diameter_um',plan.Config.Diameter_um,'mosaic_overlap',mosaic.Overlap, ...
        'acquisition_mode','native slow-Z volumes','num_volumes',nV,'z_series_um',zs.');
    base=saveScanImageMetadata(app,extra);
    config=configure_grab_basename(raw,stem,'HSI',si,'UserMetadata',base);
    sliceQueue=WPMosaicSliceQueue(stack,nZ);
    sliceQueue.Prepared=base;sliceQueue.Prepared.tile_index=tiles(1);
    sliceQueue.Prepared.volume_index=1;sliceQueue.Prepared.z_index=1;
    sliceQueue.Prepared.requested_xyz_um=[mosaic.XY(tiles(1),:) zs(1)];
    nativeResume=[];
    if isprop(stack,'hZs'),nativeResume=@()wpResumeNativeMosaicSlice(stack,si);end
    wpMosaicContinuation('register',stack,@sliceQueue.defer,nativeResume);
    if preserveZ,wpMosaicContinuation('protectZ',stack);end
    wpMosaicContinuation('service',stack,@abortRequested);
    wpMosaicContinuation('snapshot',stack,@prepareSliceMetadata);
    continuationGuard=onCleanup(@()wpMosaicContinuation('clear',stack));
    listener=addlistener(si.hUserFunctions,'sliceDone',@sliceQueue.record);
    guard=onCleanup(@()delete(listener));
    try
        wpMosaicHardwareTrace('grab_start',struct('tiles',nV,'slices',nZ,'preserveZ',preserveZ));
        progress(struct('status','imaging','phase',phase,'tile',1,'tiles',nV, ...
            'layer',0,'layers',nZ,'completedSegments',0));
        out=grab_and_save_with_metadata('HSI',si,'Config',config,'Metadata',base, ...
            'TimeoutSec',max(600,nV*nZ*fps*10),'CancelFcn',@abortRequested,'PageMetadataFcn',@pageMetadata);
        wpMosaicHardwareTrace('grab_return');
    catch ME
        clear guard;
        clear continuationGuard;
        if ~isempty(pendingMove),try client.stop();catch,end;end
        if ~isempty(callbackError),rethrow(callbackError);end
        rethrow(ME);
    end
    clear guard; % Break the listener/nested-workspace reference cycle now.
    clear continuationGuard;
    if ~isempty(callbackError),rethrow(callbackError);end
    if any(cellfun(@isempty,positions),'all'),error('WPImaging:Incomplete','Native acquisition did not complete every requested slice.');end
    captures=cell(1,nV);
    for volumeIndex=1:nV
        capture=out;capture.metadata=positions{volumeIndex,1};capture.planeMetadata=positions(volumeIndex,:);
        capture.pageIndex=out.pageIndex(out.pageIndex(:,1)==tiles(volumeIndex),:);
        captures{volumeIndex}=capture;
        progress(struct('status','imaging','phase',phase,'tile',tiles(volumeIndex),'tiles',size(mosaic.XY,1), ...
            'layer',nZ,'layers',nZ,'completedSegments',0,'capture',capture));
    end
    trace.positions=positions;trace.recoveries=client.TelemetryRecoveryCount;
    function processSlice(v,zi,md)
        try
            wpMosaicHardwareTrace('process_slice',struct('volume',v,'slice',zi,'callbackPhase',sliceQueue.Phase));
            lastProgress=tic;
            if v<1||v>nV||zi<1||zi>nZ,error('WPImaging:Counters','Unexpected slow-Z volume counters.');end
            % ScanImage owns active beam AO and inter-slice blanking. A manual
            % setPowerFraction here competes with its reserved DAQ AO task.
            if abs(md.xyz_um(3)-zs(zi))>.1,error('WPImaging:ZPosition','Prepared slice Z differs from the requested plane.');end
            if md.volume_index~=v||md.z_index~=zi,error('WPImaging:Counters','Slice position snapshot does not match native counters.');end
            if abs(double(si.hRoiManager.scanZoomFactor)-plan.Config.ImagingZoom)>1e-8
                error('WPImaging:Zoom','Zoom changed during native volume acquisition.');
            end
            assertPosition(mosaic.XY(tiles(v),:));
            positions{v,zi}=md;
            update=struct('status','imaging','phase',phase,'tile',tiles(v),'tiles',size(mosaic.XY,1), ...
                'layer',zi,'layers',nZ,'completedSegments',0);
            if zi==nZ,update.checkpoint=positions;end
            updates{end+1}=update;
            if cancelled(),error('WPImaging:Cancelled','Mosaic cancelled at slice boundary.');end
            if zi==nZ&&v<nV
                pendingTarget=mosaic.XY(tiles(v+1),:);
                wpMosaicHardwareTrace('xy_submit_begin',struct('nextVolume',v+1,'target',mosaic.XY(tiles(v+1),:)));
                pendingMove=movementRequest(app,'stage',mosaic.XY(tiles(v+1),:),true);
                wpMosaicHardwareTrace('xy_submit_return',struct('id',pendingMove));
            end
            lastProgress=tic;
        catch ME
            callbackError=ME;
            try si.abort();catch,end
        end
    end
    function md=pageMetadata(description)
        client.serviceTick('receive');
        drainSlices(); % Includes the final event, before ScanImage returned idle.
        if ~isempty(callbackError),rethrow(callbackError);end
        md=wpMosaicFrameMetadata(description,positions,fps,nZ);
    end
    function tf=abortRequested()
        if ~isempty(callbackError),tf=true;return;end
        try
            client.serviceTick('receive');
            drainSlices();
            if ~isempty(callbackError),tf=true;return;end
            while ~isempty(updates)
                update=updates{1};updates(1)=[];progress(update);
            end
            if ~cancelled()&&~isempty(sliceQueue.Continuation)
                ready=isempty(pendingMove);
                if ~ready
                    result=client.result(pendingMove);
                    if any(strcmp(result.phase,{'failed','rejected','stopped','unknown'}))
                        error('WPImaging:MoveFailed','Mosaic XY move failed: %s',result.detail);
                    end
                    % Finish client calls before inspecting a stable value copy.
                    % Avoid JIT chained handle/struct reads in this retained
                    % acquisition workspace (native rdot crash investigation).
                    fresh=client.isFresh();
                    traceCompletion=strcmp(result.phase,'completed')&&~strcmp(lastCheckedMove,pendingMove);
                    if traceCompletion,wpMosaicHardwareTrace('xy_completion_snapshot_begin',struct('id',pendingMove));end
                    state=client.Latest;
                    if traceCompletion,wpMosaicHardwareTrace('xy_completion_snapshot_return',struct('id',pendingMove));end
                    ready=wpMosaicMoveReady(result,state,pendingMove,fresh,pendingTarget);
                    if traceCompletion
                        wpMosaicHardwareTrace('xy_completion_checked',struct('id',pendingMove,'ready',ready));
                        lastCheckedMove=pendingMove;
                    end
                end
                if ready
                    wpMosaicHardwareTrace('xy_ready_resume',struct('id',pendingMove,'callbackPhase',sliceQueue.Phase));
                    if preserveZ&&app.isPaused,lastProgress=tic;tf=false;return;end
                    if ~preserveZ,wpChannelPause(app,cancelled);end % Outer loop only.
                    pendingMove='';resume=sliceQueue.Continuation;sliceQueue.Continuation=[];resume();lastProgress=tic;
                end
            end
        catch ME
            callbackError=ME;
        end
        if toc(lastProgress)>sliceTimeout&&isempty(callbackError)
            callbackError=MException('WPImaging:AcquisitionTimeout','No native slice completed for %g seconds.',sliceTimeout);
        end
        tf=cancelled()||~isempty(callbackError);
        if tf&&~isempty(pendingMove),try client.stop();catch,end;end
    end
    function drainSlices()
        completed=sliceQueue.take();
        for k=1:numel(completed)
            item=completed{k};processSlice(item.volume,item.slice,item.metadata);
            if ~isempty(callbackError),return;end
        end
    end
    function prepareSliceMetadata()
        if cancelled(),error('WPImaging:Cancelled','Mosaic cancelled before the next native trigger.');end
        v=double(stack.volumesDone)+1;zi=double(stack.slicesDone)+1;
        if v>nV||zi>nZ,error('WPImaging:Counters','Invalid next-slice counters.');end
        actualZ=wpGetTrackedZ(app);state=assertPosition(mosaic.XY(tiles(v),:));
        md=base;xy=state.reported_xy_um(:).';
        md.x_um=xy(1);md.y_um=xy(2);md.z_um=actualZ;md.xyz_um=[xy actualZ];
        md.tile_index=tiles(v);md.volume_index=v;md.z_index=zi;
        md.requested_xyz_um=[mosaic.XY(tiles(v),:) zs(zi)];
        md.stage_session=state.session;md.stage_state_sequence=state.sequence;
        sliceQueue.Prepared=md;
        wpMosaicHardwareTrace('position_snapshot_prepared',struct('volume',v,'slice',zi,'xyz',md.xyz_um));
    end
    function state=assertPosition(xy)
        % Cached telemetry only: no wait/recovery loop on the native callback.
        state=client.Latest;
        if ~client.isFresh()||state.moving||~isempty(state.active_id)||any(abs(state.reported_xy_um(:)-xy(:))>2)
            error('WPImaging:XYPosition','Stage is not confirmed at the mosaic tile.');
        end
    end
end
