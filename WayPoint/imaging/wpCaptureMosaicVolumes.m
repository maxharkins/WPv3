function [captures,trace]=wpCaptureMosaicVolumes(app,plan,mosaic,tiles,phase,raw,stem,cancelled,progress)
% One native slow-Z GRAB, one volume per XY tile. Never uses Fast Z.
    si=app.hSI;stack=si.hStackManager;client=wpGetStageClient(app);
    if ~isprop(stack,'wpMosaicContinuationSupported')
        error('WPImaging:ContinuationHook','Asynchronous mosaics require the WP slow-Z continuation hook. Run tools/install_mosaic_continuation.ps1 against the active ScanImage StackManager.m, then restart MATLAB.');
    end
    zs=mosaic.Z{tiles(1)}(:);nZ=numel(zs);nV=numel(tiles);fps=double(stack.framesPerSlice);
    allXY=mosaic.XY;tileXY=allXY(tiles,:);tileCount=size(allXY,1);
    imagingZoom=plan.Config.ImagingZoom;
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
    pendingMove='';pendingTarget=[];pendingVolume=[];deferredSince=[];lastCheckedMove='';updates={};
    lastProgress=tic;framePeriod=1;
    try framePeriod=double(si.hRoiManager.scanFramePeriod);catch,end
    sliceTimeout=max(60,fps*framePeriod*3+10);
    trace=struct('mode','native_slow_Z_volumes','volumes',nV,'slices',nZ,'positions',{{}},'recoveries',0);
    beam.setPowerFraction(0);wpMoveStageRecover(app,tileXY(1,:),cancelled);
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
    sliceQueue.Prepared.requested_xyz_um=[tileXY(1,:) zs(1)];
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
        wpMosaicHardwareTrace('grab_start',struct('runId',plan.Config.RunId,'stem',stem, ...
            'tiles',nV,'slices',nZ,'framesPerSlice',fps,'sliceTimeout_s',sliceTimeout, ...
            'preserveZ',preserveZ,'sliceTraceVersion',4));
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
    function processSlice(v,zi,md,source)
        sliceTrace=struct('volume',v,'slice',zi,'source',source);
        try
            wpMosaicHardwareTrace('process_slice_enter',sliceTrace);
            sliceTrace.callbackPhase=sliceQueue.Phase;
            wpMosaicHardwareTrace('process_slice',sliceTrace);
            lastProgress=tic;
            if v<1||v>nV||zi<1||zi>nZ,error('WPImaging:Counters','Unexpected slow-Z volume counters.');end
            % ScanImage owns active beam AO and inter-slice blanking. A manual
            % setPowerFraction here competes with its reserved DAQ AO task.
            wpMosaicHardwareTrace('process_slice_z_check_begin',sliceTrace);
            measured=md.xyz_um;
            if abs(measured(3)-zs(zi))>.1,error('WPImaging:ZPosition','Prepared slice Z differs from the requested plane.');end
            wpMosaicHardwareTrace('process_slice_metadata_volume_read_begin',sliceTrace);
            metadataVolume=md.volume_index;
            wpMosaicHardwareTrace('process_slice_metadata_layer_read_begin',sliceTrace);
            metadataLayer=md.z_index;
            if metadataVolume~=v||metadataLayer~=zi,error('WPImaging:Counters','Slice position snapshot does not match native counters.');end
            wpMosaicHardwareTrace('process_slice_roi_manager_read_begin',sliceTrace);
            roiManager=si.hRoiManager;
            wpMosaicHardwareTrace('process_slice_zoom_read_begin',sliceTrace);
            if abs(double(roiManager.scanZoomFactor)-imagingZoom)>1e-8
                error('WPImaging:Zoom','Zoom changed during native volume acquisition.');
            end
            wpMosaicHardwareTrace('process_slice_xy_check_begin',sliceTrace);
            [endXY,endSession,endSequence]=readMosaicStagePosition(client,tileXY(v,:),sliceTrace,cancelled);
            % The pre-trigger measurement is the best available capture position.
            % Preserve the later measurement separately; it cannot prove where
            % the stage was throughout the exposure.
            md.stage_post_slice_xy_um=endXY;
            md.stage_post_slice_session=endSession;
            md.stage_post_slice_sequence=endSequence;
            md.stage_position_changed_during_slice=any(abs(endXY-md.xyz_um(1:2))>2);
            md.stage_session_changed_during_slice=~strcmp(endSession,md.stage_session);
            if md.stage_position_changed_during_slice||md.stage_session_changed_during_slice
                warning('WPImaging:PositionUncertain', ...
                    'Tile %d slice %d: stage position or session changed between readings; stitching uses the pre-exposure position.',tiles(v),zi);
            end
            wpMosaicHardwareTrace('process_slice_store_position_begin',sliceTrace);
            positions{v,zi}=md;
            wpMosaicHardwareTrace('process_slice_build_update_begin',sliceTrace);
            update=struct('status','imaging','phase',phase,'tile',tiles(v),'tiles',tileCount, ...
                'layer',zi,'layers',nZ,'completedSegments',0);
            wpMosaicHardwareTrace('process_slice_attach_checkpoint_begin',sliceTrace);
            if zi==nZ,update.checkpoint=positions;end
            wpMosaicHardwareTrace('process_slice_enqueue_update_begin',sliceTrace);
            updates{end+1}=update;
            wpMosaicHardwareTrace('process_slice_cancel_check_begin',sliceTrace);
            if cancelled(),error('WPImaging:Cancelled','Mosaic cancelled at slice boundary.');end
            wpMosaicHardwareTrace('process_slice_cancel_check_return',sliceTrace);
            if zi==nZ&&v<nV
                wpMosaicHardwareTrace('process_slice_next_target_begin',sliceTrace);
                pendingVolume=v+1;
                pendingTarget=tileXY(pendingVolume,:);
                wpMosaicHardwareTrace('xy_submit_begin',struct('nextVolume',pendingVolume,'target',pendingTarget));
                submitNextMove();
            end
            lastProgress=tic;
            wpMosaicHardwareTrace('process_slice_return',sliceTrace);
        catch ME
            callbackError=ME;
            sliceTrace.identifier=ME.identifier;
            sliceTrace.message=ME.message;
            sliceTrace.stack=ME.stack;
            wpMosaicHardwareTrace('process_slice_error',sliceTrace);
            try si.abort();catch,end
        end
    end
    function md=pageMetadata(description)
        client.serviceTick('receive');
        drainSlices('page_metadata'); % Includes the final event, before ScanImage returned idle.
        if ~isempty(callbackError),rethrow(callbackError);end
        md=wpMosaicFrameMetadata(description,positions,fps,nZ);
    end
    function tf=abortRequested()
        % A yielding progress or ScanImage callback can reenter the service.
        % Only the outer call may consume the queue or resume acquisition.
        serviceGuard=sliceQueue.beginService();
        if isempty(serviceGuard),tf=false;return;end
        if ~isempty(callbackError),tf=true;return;end
        try
            client.serviceTick('receive');
            drainSlices('acquisition_service');
            if ~isempty(callbackError),tf=true;return;end
            while ~isempty(updates)
                update=updates{1};updates(1)=[];progress(update);
            end
            if ~cancelled()&&~isempty(sliceQueue.Continuation)
                if ~isempty(deferredSince)
                    if toc(deferredSince)>=30
                        error('WPImaging:StageTelemetryTimeout','Stage telemetry stayed stale for 30 seconds. The next mosaic move was not sent.');
                    end
                    if client.isFresh(),submitNextMove();end
                end
                ready=isempty(pendingMove)&&isempty(deferredSince);
                if ~isempty(pendingMove)
                    result=client.result(pendingMove);
                    if any(strcmp(result.phase,{'failed','rejected','stopped','unknown'}))
                        detail=result.detail;
                        if strcmp(result.phase,'rejected')&&startsWith(detail,'Duplicate or out-of-order request ID')
                            detail=['The XY stage service rejected the move because it had already ' ...
                                'processed this request ID or a higher one.'];
                        end
                        error('WPImaging:MoveFailed',['Mosaic stopped before tile %d of %d (XY request %s).\n\n' ...
                            '%s\n\nCheck the XY stage position before restarting the mosaic.'], ...
                            pendingVolume,nV,pendingMove,detail);
                    end
                    traceCompletion=strcmp(result.phase,'completed')&&~strcmp(lastCheckedMove,pendingMove);
                    % Only expand the telemetry trace once per completed request.
                    if traceCompletion
                        wpMosaicHardwareTrace('xy_completion_snapshot_begin',struct('id',pendingMove,'target',pendingTarget));
                    end
                    [fresh,state]=client.isFresh();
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
                    wpMosaicHardwareTrace('xy_resume_take_continuation_begin');
                    pendingMove='';resume=sliceQueue.Continuation;sliceQueue.Continuation=[];
                    wpMosaicHardwareTrace('xy_resume_call_begin');
                    resume();
                    lastProgress=tic;
                    wpMosaicHardwareTrace('xy_resume_call_return');
                end
            end
            if toc(lastProgress)>sliceTimeout&&isempty(callbackError)
                wpMosaicHardwareTrace('native_slice_timeout',struct('secondsSinceProgress',toc(lastProgress), ...
                    'pendingMove',pendingMove,'callbackPhase',sliceQueue.Phase));
                error('WPImaging:AcquisitionTimeout','No native slice completed for %g seconds.',sliceTimeout);
            end
        catch ME
            callbackError=ME;
            wpMosaicHardwareTrace('acquisition_service_error',struct('identifier',ME.identifier, ...
                'message',ME.message,'stack',ME.stack));
        end
        tf=cancelled()||~isempty(callbackError);
        if tf&&~isempty(pendingMove),try client.stop();catch,end;end
    end
    function submitNextMove()
        try
            pendingMove=movementRequest(app,'stage',pendingTarget,true,@wpMosaicHardwareTrace);
        catch ME
            % Only retry failures raised before a request ID was allocated.
            if ~strcmp(ME.identifier,'WPStage:Stale'),rethrow(ME);end
            if isempty(deferredSince)
                deferredSince=tic;
                wpMosaicHardwareTrace('xy_submit_deferred_for_telemetry',struct('target',pendingTarget));
            end
            return;
        end
        deferredSince=[];
        wpMosaicHardwareTrace('xy_submit_return',struct('id',pendingMove));
    end
    function drainSlices(source)
        completed=sliceQueue.take();
        if isempty(completed),return;end
        wpMosaicHardwareTrace('slice_drain_begin',struct('source',source,'count',numel(completed)));
        for k=1:numel(completed)
            item=completed{k};processSlice(item.volume,item.slice,item.metadata,source);
            if ~isempty(callbackError),return;end
        end
        wpMosaicHardwareTrace('slice_drain_return',struct('source',source));
    end
    function prepareSliceMetadata()
        wpMosaicHardwareTrace('position_snapshot_cancel_check_begin');
        if cancelled(),error('WPImaging:Cancelled','Mosaic cancelled before the next native trigger.');end
        wpMosaicHardwareTrace('position_snapshot_volume_counter_begin');
        v=double(stack.volumesDone)+1;
        wpMosaicHardwareTrace('position_snapshot_slice_counter_begin',struct('volume',v));
        zi=double(stack.slicesDone)+1;
        if v>nV||zi>nZ,error('WPImaging:Counters','Invalid next-slice counters.');end
        context=struct('volume',v,'slice',zi,'source','before_trigger');
        wpMosaicHardwareTrace('position_snapshot_z_read_begin',context);
        actualZ=wpGetTrackedZ(app);
        [xy,session,sequence]=readMosaicStagePosition(client,tileXY(v,:),context,cancelled);
        if cancelled(),error('WPImaging:Cancelled','Mosaic cancelled before the next native trigger.');end
        wpMosaicHardwareTrace('position_snapshot_build_metadata_begin',context);
        md=base;
        md.x_um=xy(1);md.y_um=xy(2);md.z_um=actualZ;md.xyz_um=[xy actualZ];
        md.tile_index=tiles(v);md.volume_index=v;md.z_index=zi;
        md.requested_xyz_um=[tileXY(v,:) zs(zi)];
        md.stage_session=session;md.stage_state_sequence=sequence;
        wpMosaicHardwareTrace('position_snapshot_store_metadata_begin',context);
        sliceQueue.Prepared=md;
        wpMosaicHardwareTrace('position_snapshot_prepared',struct('volume',v,'slice',zi,'xyz',md.xyz_um));
    end
end

function [xy,session,sequence]=readMosaicStagePosition(client,target,context,cancelled)
% Keep handle and struct access out of the retained acquisition workspace.
% Refresh stale telemetry before validating the session and tile position.
    if nargin<4,cancelled=@()false;end
    if cancelled(),error('WPStage:Cancelled','Mosaic cancelled while checking tile telemetry.');end
    context.target=target;
    client.serviceTick('receive');
    wpMosaicHardwareTrace('mosaic_xy_freshness_call_begin',context);
    [fresh,state]=client.isFresh(500,@wpMosaicHardwareTrace);
    wpMosaicHardwareTrace('mosaic_xy_freshness_call_return',struct('fresh',fresh));
    if ~fresh
        wpMosaicHardwareTrace('mosaic_xy_refresh_begin',context);
        state=client.waitForFresh(30,cancelled);
        wpMosaicHardwareTrace('mosaic_xy_refresh_return',context);
    end
    if cancelled(),error('WPStage:Cancelled','Mosaic cancelled while refreshing tile telemetry.');end
    wpMosaicHardwareTrace('mosaic_xy_moving_read_begin');
    moving=state.moving;
    wpMosaicHardwareTrace('mosaic_xy_active_request_read_begin');
    active=state.active_id;
    wpMosaicHardwareTrace('mosaic_xy_reported_position_read_begin');
    position=state.reported_xy_um;
    wpMosaicHardwareTrace('mosaic_xy_validate_position_begin', ...
        struct('moving',moving,'active',active,'actual',position,'target',target));
    if (~isequal(moving,false)&&~isequal(moving,0))||~isempty(active)|| ...
            ~isnumeric(position)||numel(position)~=2||any(~isfinite(position(:)))
        error('WPImaging:XYPosition','Stage position is invalid or the stage is moving.');
    end
    xy=position(:).';
    wpMosaicHardwareTrace('mosaic_xy_session_read_begin');
    session=state.session;
    wpMosaicHardwareTrace('mosaic_xy_sequence_read_begin');
    sequence=state.sequence;
    wpMosaicHardwareTrace('mosaic_xy_snapshot_check_return', ...
        struct('actual',xy,'session',session,'sequence',sequence));
end
