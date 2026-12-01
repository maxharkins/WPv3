function metadata = saveScanImageMetadata(app,extra,sidecar)
% Snapshot measured Prior XY and absolute ScanImage Z, never assumed SI XY.
    if nargin<2,extra=struct();end
    if nargin<3,sidecar='';end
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
    metadata.zoom_factor=double(app.hSI.hRoiManager.scanZoomFactor);
    [metadata.fov_um,geometry]=wpImagingFOV(metadata.zoom_factor);
    if ~isempty(geometry),metadata.image_geometry_source=geometry.Source;end
    metadata.capture_utc=char(datetime('now','TimeZone','UTC','Format','yyyy-MM-dd''T''HH:mm:ss.SSSXXX'));
    try metadata.channels=app.hSI.hChannels.channelSave;catch,end
    try metadata.imaging_power_pct=app.hSI.hBeams.powers;catch,end
    try metadata.lines_per_frame=app.hSI.hRoiManager.linesPerFrame;metadata.pixels_per_line=app.hSI.hRoiManager.pixelsPerLine;catch,end
    try metadata.imaging_pdt_s=app.hSI.hScan2D.scanPixelTimeMean;catch,end
    if ~isempty(sidecar)
        fid=fopen(sidecar,'w');if fid<0,error('WPImaging:Metadata','Cannot write metadata sidecar.');end
        guard=onCleanup(@()fclose(fid));fprintf(fid,'%s',jsonencode(metadata));
    end
end
