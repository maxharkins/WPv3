function [captures,trace]=wpCaptureMosaicVolumes(app,plan,mosaic,tiles,phase,raw,stem,cancelled,progress)
% One native slow-Z GRAB, one volume per XY tile. Never uses Fast Z.
    si=app.hSI;stack=si.hStackManager;client=wpGetStageClient(app);
    zs=mosaic.Z{tiles(1)}(:);nZ=numel(zs);nV=numel(tiles);fps=double(stack.framesPerSlice);
    if ~isfinite(fps)||fps<1,error('WPImaging:Frames','Finite frames per slice required.');end
    stack.enable=false;stack.stackMode='slow';stack.stackActuator='motor';
    stack.stackDefinition='arbitrary';stack.arbitraryZs=zs;stack.numSlices=nZ;stack.numVolumes=nV;stack.enable=true;
    if numel(stack.zs)~=nZ*fps || any(abs(stack.zs(:)-repelem(zs,fps))>.01)
        error('WPImaging:Stack','ScanImage did not accept the requested zeroed sample-Z series.');
    end
    beam=si.hScan2D.hBeams{1};positions=cell(nV,nZ);callbackError=[];
    lastProgress=tic;framePeriod=1;
    try framePeriod=double(si.hRoiManager.scanFramePeriod);catch,end
    sliceTimeout=max(60,fps*framePeriod*3+10);
    trace=struct('mode','native_slow_Z_volumes','volumes',nV,'slices',nZ,'positions',{{}},'recoveries',0);
    beam.setPowerFraction(0);wpMoveStageRecover(app,mosaic.XY(tiles(1),:),cancelled);
    wpMoveTrackedZ(app,zs(1));wpChannelPause(app,cancelled);
    extra=struct('channel_run_id',plan.Config.RunId,'phase',phase,'channel_endpoints_um',[plan.A;plan.B], ...
        'channel_diameter_um',plan.Config.Diameter_um,'mosaic_overlap',mosaic.Overlap, ...
        'acquisition_mode','native slow-Z volumes','num_volumes',nV,'z_series_um',zs.');
    base=saveScanImageMetadata(app,extra);
    config=configure_grab_basename(raw,stem,'HSI',si,'UserMetadata',base);
    listener=addlistener(si.hUserFunctions,'sliceDone',@sliceDone);
    guard=onCleanup(@()delete(listener));
    try
        out=grab_and_save_with_metadata('HSI',si,'Config',config,'Metadata',base, ...
            'TimeoutSec',max(600,nV*nZ*fps*10),'CancelFcn',@abortRequested,'PageMetadataFcn',@pageMetadata);
    catch ME
        clear guard;
        if ~isempty(callbackError),rethrow(callbackError);end
        rethrow(ME);
    end
    clear guard; % Break the listener/nested-workspace reference cycle now.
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
    function sliceDone(~,~)
        try
            lastProgress=tic;
            v=double(stack.volumesDone)+1;zi=double(stack.slicesDone);
            if zi==0,v=v-1;zi=nZ;end
            if v<1||v>nV||zi<1||zi>nZ,error('WPImaging:Counters','Unexpected slow-Z volume counters.');end
            beam.setPowerFraction(0);
            actualZ=wpGetTrackedZ(app);
            if abs(actualZ-zs(zi))>.1,error('WPImaging:ZPosition','Native slice Z %g differs from expected %g.',actualZ,zs(zi));end
            if abs(double(si.hRoiManager.scanZoomFactor)-plan.Config.ImagingZoom)>1e-8
                error('WPImaging:Zoom','Zoom changed during native volume acquisition.');
            end
            wpAssertStageAt(app,mosaic.XY(tiles(v),:));
            md=base;xy=client.Latest.reported_xy_um(:).';
            md.x_um=xy(1);md.y_um=xy(2);md.z_um=actualZ;md.xyz_um=[xy actualZ];
            md.tile_index=tiles(v);md.z_index=zi;md.volume_index=v;
            md.requested_xyz_um=[mosaic.XY(tiles(v),:) zs(zi)];
            md.stage_session=client.Latest.session;md.stage_state_sequence=client.Latest.sequence;
            positions{v,zi}=md;
            update=struct('status','imaging','phase',phase,'tile',tiles(v),'tiles',size(mosaic.XY,1), ...
                'layer',zi,'layers',nZ,'completedSegments',0);
            if zi==nZ,update.checkpoint=positions;end
            progress(update);
            if cancelled(),error('WPImaging:Cancelled','Mosaic cancelled at slice boundary.');end
            wpChannelPause(app,cancelled);
            if zi==nZ&&v<nV
                wpMoveStageRecover(app,mosaic.XY(tiles(v+1),:),cancelled);
            end
            lastProgress=tic;
        catch ME
            callbackError=ME;
            try si.abort();catch,end
        end
    end
    function md=pageMetadata(description)
        if ~isempty(callbackError),rethrow(callbackError);end
        md=wpMosaicFrameMetadata(description,positions,fps,nZ);
    end
    function tf=abortRequested()
        if toc(lastProgress)>sliceTimeout&&isempty(callbackError)
            callbackError=MException('WPImaging:AcquisitionTimeout','No native slice completed for %g seconds.',sliceTimeout);
        end
        tf=cancelled()||~isempty(callbackError);
    end
end
