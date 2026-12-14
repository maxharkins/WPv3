function metadata = saveScanImageMetadata(app,extra,sidecar)
% saveScanImageMetadata(notes): prepare a uniquely named manual ScanImage GRAB.
% Uses the existing base-workspace hWP, saves a JSON beside the upcoming TIFF,
% sets ScanImage's basename/counter and enables saving. Does not start GRAB.
% Keep position/settings unchanged until GRAB. Repeat this call for each image.
% saveScanImageMetadata(app,extra,sidecar): existing snapshot-only API used by WP.
% Snapshot measured Prior XY and absolute ScanImage Z, never assumed SI XY.
    manual=nargin==0 || ischar(app) || isstring(app);
    if manual
        if nargin>1,error('WPImaging:Arguments','Use saveScanImageMetadata(notes) for a manual GRAB.');end
        if nargin==0,notes='';else,notes=app;end
        if ~(ischar(notes)&&(isrow(notes)||isempty(notes))) && ~(isstring(notes)&&isscalar(notes))
            error('WPImaging:Arguments','Notes must be a character row or scalar string.');
        end
        if ~evalin('base',"exist('hWP','var')")
            error('WPImaging:AppMissing', ...
                'The existing WayPoint instance must be available as hWP in the base workspace. Alternatively use saveScanImageMetadata(hWP,struct(''notes'',notes),sidecar).');
        end
        app=evalin('base','hWP');
        extra=struct('notes',char(notes));sidecar='';
        if ~strcmpi(app.hSI.acqState,'idle')
            error('WPImaging:Busy','Stop ScanImage acquisition before preparing metadata.');
        end
        saveDir=char(app.hSI.hScan2D.logFilePath);
        if isempty(saveDir)||~isfolder(saveDir)
            error('WPImaging:SaveDirectory','Select an existing ScanImage save directory first.');
        end
    else
    if nargin<2,extra=struct();end
    if nargin<3,sidecar='';end
    end
    if ~isstruct(extra)||~isscalar(extra)
        error('WPImaging:Arguments','Extra metadata must be a scalar struct.');
    end
    client=wpGetStageClient(app);client.waitForFresh(10,@()app.isCancelled);client.assertReady();
    z=wpGetTrackedZ(app);
    if ~isfinite(z),error('WPImaging:Position','Measured Z is unknown.');end
    metadata=extra;
    xy=client.Latest.reported_xy_um(:).';
    metadata.x_um=xy(1);metadata.y_um=xy(2);metadata.z_um=z;
    metadata.xyz_um=[xy z];metadata.position_source='Prior reported XY / ScanImage zeroed sample Z';
    metadata.z_position_source='Queried ScanImage samplePosition(3), relative to sample zero';
    metadata.z_verified_by_readback=true;
    metadata.stage_session=client.Latest.session;
    metadata.stage_state_sequence=client.Latest.sequence;
    metadata.objective_calibration=wpObjectiveProfile();
    metadata.zoom_factor=double(app.hSI.hRoiManager.scanZoomFactor);
    [metadata.fov_um,geometry]=wpImagingFOV(metadata.zoom_factor);
    if ~isempty(geometry),metadata.image_geometry_source=geometry.Source;end
    metadata.capture_utc=char(datetime('now','TimeZone','UTC','Format','yyyy-MM-dd''T''HH:mm:ss.SSSXXX'));
    try metadata.channels=app.hSI.hChannels.channelSave;catch,end
    try metadata.imaging_power_pct=app.hSI.hBeams.powers;catch,end
    try metadata.lines_per_frame=app.hSI.hRoiManager.linesPerFrame;metadata.pixels_per_line=app.hSI.hRoiManager.pixelsPerLine;catch,end
    try metadata.imaging_pdt_s=app.hSI.hScan2D.scanPixelTimeMean;catch,end
    if manual
        stem=['image_' char(datetime('now','Format','yyyyMMdd_HHmmss_SSS'))];
        cfg=configure_grab_basename(saveDir,stem,'HSI',app.hSI, ...
            'UserMetadata',metadata,'IncludeDepthMetadata',false);
        app.hSI.hScan2D.logFileCounter=1;
        app.hSI.hChannels.loggingEnable=true;
        metadata.log_file_path=cfg.saveDir;
        metadata.log_file_stem=cfg.baseNameResolved;
        metadata.log_file_counter=1;
        metadata.expected_tiff=fullfile(cfg.saveDir,[cfg.baseNameResolved '_00001.tif']);
        sidecar=fullfile(cfg.saveDir,[cfg.baseNameResolved '_00001.json']);
        metadata.metadata_sidecar=sidecar;
        metadata.metadata_timing='Snapshot before manual GRAB';
    end
    if ~isempty(sidecar)
        fid=fopen(sidecar,'w');if fid<0,error('WPImaging:Metadata','Cannot write metadata sidecar.');end
        guard=onCleanup(@()fclose(fid));fprintf(fid,'%s',jsonencode(metadata));
    end
    if manual
        fprintf('Metadata saved: %s\nScanImage basename: %s\nReady for GRAB (Save enabled).\n',sidecar,metadata.log_file_stem);
    end
end
