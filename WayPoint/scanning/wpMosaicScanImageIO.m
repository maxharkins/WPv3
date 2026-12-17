function io=wpMosaicScanImageIO(app,openLoop,plan)
% Native ScanImage GRAB at each XY tile; only zoom/logging are configured by WP.
    si=app.hSI;
    assert(strcmpi(si.acqState,'idle'),'WPMosaic:Busy','Stop ScanImage before starting a mosaic.');
    assert(~isempty(si.hChannels.channelSave),'WPMosaic:Channels','Select at least one ScanImage channel to save.');
    c=plan.Imaging; frame=wpStageFrame(app.Stage);
    context=wpMosaicSaveContext(c.SaveRoot);
    folder=context.Raw;
    id=['mosaic-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '-' char(java.util.UUID.randomUUID())];
    file=fullfile(context.Log,[id '-manifest.mat']); closed=false;
    manifest=struct('Status','running','Plan',plan,'RunID',id,'SaveDirectory',folder, ...
        'StartedAt',datetime('now'),'OpenLoopMotion',openLoop,'Captures',{{}},'Error','');
    checkpoint();
    si.hRoiManager.scanZoomFactor=c.Zoom;
    assert(abs(si.hRoiManager.scanZoomFactor-c.Zoom)<1e-8,'WPMosaic:Zoom','Imaging zoom was not applied.');
    si.hChannels.loggingEnable=true;
    si.hScan2D.logFilePath=folder; si.hScan2D.logFileStem=id; si.hScan2D.logFileCounter=1;
    io=struct('Capture',@capture,'Close',@closeIO,'Finish',@finish);
    function capture(t,service,beforeCapture)
        stem=sprintf('%s-tile-%04d',id,t);
        si.hScan2D.logFilePath=folder; si.hScan2D.logFileStem=stem; si.hScan2D.logFileCounter=1;
        si.hChannels.loggingEnable=true;
        assert(abs(si.hRoiManager.scanZoomFactor-c.Zoom)<1e-8,'WPMosaic:Zoom','Imaging zoom changed.');
        service(); beforeCapture();
        settings=wpScanImageMosaicSettings(si);
        xy=app.Stage.Position-frame.ZeroOffset; source='Reported XY before native ScanImage GRAB';
        if openLoop, xy=plan.Tiles(t).XY; source='Requested XY target; open-loop arrival unverified'; end
        md=struct('mosaic_run_id',id,'tile_index',t, ...
            'xyz_um',[xy NaN],'x_um',xy(1),'y_um',xy(2),'z_um',NaN, ...
            'requested_xyz_um',[plan.Tiles(t).XY NaN], ...
            'fov_um',[plan.FieldSize_um plan.FieldSize_um], ...
            'zoom_factor',c.Zoom,'objective_calibration',c.Objective,'position_source',source, ...
            'xy_verified_by_readback',~openLoop,'position_verified',false, ...
            'stage_session',app.Stage.SessionID,'stage_state_sequence',app.Stage.SequenceNumber, ...
            'stage_zero_offset_um',frame.ZeroOffset,'stage_reported_xy_um',app.Stage.Position, ...
            'channels',settings.Channels,'imaging_power_pct',settings.Powers, ...
            'scanimage_settings',settings, ...
            'capture_utc',char(datetime('now','TimeZone','UTC','Format','yyyy-MM-dd''T''HH:mm:ss.SSSXXX')));
        try
            out=grab_and_save_with_metadata('HSI',si,'TimeoutSec',600, ...
                'ServiceFcn',service,'BeforeGrab',beforeCapture,'PositionMetadata',md, ...
                'PageMetadataFcn',@(description)wpNativeMosaicPageMetadata(description,settings,md));
        catch err
            finish('failed',err.message); rethrow(err);
        end
        manifest.Captures{end+1}=out; checkpoint();
        setappdata(app.UIFigure,'WPLastMosaicCapture',out);
        try
            wpShowMosaicCapture(app,out);
        catch err
            warning('WPMosaic:Preview','Saved capture preview: %s',err.message);
        end
    end
    function checkpoint()
        temporary=[file '.tmp']; save(temporary,'manifest','-mat');
        movefile(temporary,file,'f');
        if isvalid(app) && isgraphics(app.UIFigure), setappdata(app.UIFigure,'WPLastMosaicManifest',file); end
    end
    function result=finish(status,detail)
        manifest.Status=status; manifest.Error=detail; manifest.FinishedAt=datetime('now');
        checkpoint(); result=manifest;
    end
    function closeIO()
        if closed, return; end
        closed=true;
        if ~strcmpi(si.acqState,'idle'), si.abort(); end
        % Keep the requested zoom, enabled logging and experiment output location.
        % Image, stack, channel, timing and power settings belong to ScanImage.
    end
end
