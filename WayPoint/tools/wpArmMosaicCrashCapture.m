function root=wpArmMosaicCrashCapture(app)
% Arm diagnostics only. Never start acquisition, move an axis, or set power.
    assert(strcmpi(app.hSI.acqState,'idle'),'Wait for acquisition to finish before arming diagnostics.');
    repo=fileparts(fileparts(mfilename('fullpath')));
    root=fullfile(repo,'build','crash-capture',char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')));
    mkdir(root);mkdir(fullfile(root,'source'));
    diary(fullfile(root,'matlab-diary.log'));
    wpMosaicHardwareTrace('configure',fullfile(root,'checkpoints.jsonl'));
    files={'wpCaptureMosaicVolumes','wpMosaicContinuation','wpResumeNativeMosaicSlice', ...
        'WPMosaicSliceQueue','wpOpenDesignWorkspace','wpDesignAcceptCapture','zoom2microns', ...
        'micronsToDegrees','scanimage.components.StackManager','dabs.scientifica.PMTController'};
    resolved=struct();
    for k=1:numel(files)
        paths=which(files{k},'-all');resolved.(sprintf('file%d',k))=struct('name',files{k},'paths',{paths});
        active=which(files{k});
        if ~isempty(active)&&isfile(active)
            [~,name,ext]=fileparts(active);copyfile(active,fullfile(root,'source',sprintf('%02d-%s%s',k,name,ext)));
        end
    end
    snapshot=struct('Time',char(datetime('now')),'Version',version,'PID',feature('getpid'), ...
        'Path',path,'ResolvedFiles',resolved,'Settings',app.Settings, ...
        'ChannelDisplay',app.hSI.hChannels.channelDisplay,'ChannelSave',app.hSI.hChannels.channelSave, ...
        'Zoom',app.hSI.hRoiManager.scanZoomFactor,'MosaicSettings',getappdata(app.UIFigure,'WPDesignMosaicSettings'));
    snapshot.Timers=evalc('disp(timerfindall)');
    client=wpGetStageClient(app);snapshot.StageTelemetry=client.Latest;
    save(fullfile(root,'session.mat'),'snapshot');
    setappdata(app.UIFigure,'WPDesignMosaicSaveRoot',root);
    setappdata(app.UIFigure,'WPMosaicCrashCaptureRoot',root);
    wpMosaicHardwareTrace('diagnostics_armed',struct('pid',snapshot.PID,'zoom',snapshot.Zoom));
    fprintf('\nCRASH CAPTURE ARMED: %s\nNo acquisition, stage/Z movement, zoom or power changes issued.\n',root);
end
