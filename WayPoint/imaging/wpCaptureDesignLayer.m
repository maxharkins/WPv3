function out=wpCaptureDesignLayer(app,metadata,saveDir)
% Self-contained fixed-Z capture; preserve the user's ScanImage save setup.
    si=app.hSI;
    if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true),error('WPDesign:Busy','Wait for the current WP workflow to finish.');end
    if ~strcmpi(si.acqState,'idle'),error('WPDesign:Busy','ScanImage must be idle.');end
    if si.hStackManager.enable,error('WPDesign:Stack','Disable stack acquisition to capture a single reference plane.');end
    if nargin<2||isempty(metadata),metadata=saveScanImageMetadata(app);end
    metadata.design_single_plane=true;
    if nargin<3||isempty(saveDir)
        saveDir=char(si.hScan2D.logFilePath);
        if isempty(strtrim(saveDir))
            if ~isempty(wpFindZhangBrownFolder())
                ctx=wpEnsureDailyExperimentFolder('Create',true);saveDir=ctx.subdirs.raw;
            else
                repo=fileparts(fileparts(mfilename('fullpath')));
                saveDir=fullfile(repo,'captures',char(datetime('now','Format','yyyy-MM-dd')));
            end
        end
    end
    old=struct('Path',si.hScan2D.logFilePath,'Stem',si.hScan2D.logFileStem, ...
        'Counter',si.hScan2D.logFileCounter,'Enabled',si.hChannels.loggingEnable);
    guard=onCleanup(@()restoreCaptureSettings(app,si,old));
    setappdata(app.UIFigure,'WPStageScanActive',true);
    stem=['design-layer-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS'))];
    si.hChannels.loggingEnable=true;
    cfg=configure_grab_basename(saveDir,stem,'HSI',si,'UserMetadata',metadata,'IncludeDepthMetadata',false);
    si.hScan2D.logFileCounter=1;
    out=grab_and_save_with_metadata('HSI',si,'Config',cfg,'Metadata',metadata, ...
        'PositionMetadata',metadata,'IncludeDepthMetadata',false, ...
        'CancelFcn',@()~isgraphics(app.UIFigure));
end
function restoreCaptureSettings(app,si,old)
    if isvalid(si)
        try
            si.hChannels.loggingEnable=false;
            si.hScan2D.logFilePath=old.Path;si.hScan2D.logFileStem=old.Stem;
            si.hScan2D.logFileCounter=old.Counter;si.hChannels.loggingEnable=old.Enabled;
        catch ME
            warning('WPDesign:RestoreSaving','Could not restore ScanImage save settings: %s',ME.message);
        end
    end
    if isgraphics(app.UIFigure),setappdata(app.UIFigure,'WPStageScanActive',false);end
end
