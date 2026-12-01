function manifest = wpRunChannelMosaic(app,plan,phase,cancelled,progress,withinWorkflow,saveRoot)
    if nargin<6,withinWorkflow=false;end
    if nargin<7,saveRoot='';end
    if ~isprop(app.hSI.hStackManager,'wpMosaicContinuationSupported')
        error('WPImaging:ContinuationHook','Install the WP slow-Z continuation hook in the active ScanImage StackManager and restart MATLAB before asynchronous mosaic acquisition.');
    end
    si=app.hSI;client=wpGetStageClient(app);client.waitForFresh(10,cancelled);client.assertReady();
    if ~strcmpi(si.acqState,'idle'),error('WPImaging:Busy','ScanImage must be idle before a mosaic.');end
    previousLock=isequal(getappdata(app.UIFigure,'WPStageScanActive'),true);
    if previousLock&&~withinWorkflow,error('WPImaging:Busy','A WP scan is already active.');end
    c=plan.Config;
    mosaic=wpBuildChannelMosaic(plan,c.ImagingZoom,c.TileOverlap,c.ImagingFullZ,c.ImagingZStep_um);
    boundsPlan.Tiles=struct('XY',num2cell(mosaic.XY,2));wpCheckChannelBounds(boundsPlan,client.Latest.software_bounds_um);
    currentZ=wpGetTrackedZ(app);
    if any(abs([mosaic.Z{:}]-currentZ)>=800),error('WPImaging:ZGuard','Mosaic exceeds the 800 um Z guard.');end
    old=struct('zoom',si.hRoiManager.scanZoomFactor,'stack',si.hStackManager.enable, ...
        'logging',si.hChannels.loggingEnable,'path',si.hScan2D.logFilePath, ...
        'stem',si.hScan2D.logFileStem,'powers',si.hBeams.powers);
    settings={'stackMode','stackActuator','stackDefinition','arbitraryZs','numSlices','numVolumes','closeShutterBetweenSlices'};
    old.stackSettings=struct();
    for k=1:numel(settings),old.stackSettings.(settings{k})=si.hStackManager.(settings{k});end
    guard=onCleanup(@()restoreImaging(app,si,old,previousLock));
    setappdata(app.UIFigure,'WPStageScanActive',true);
    beam=si.hScan2D.hBeams{1};beam.setPowerFraction(0);
    si.hRoiManager.scanZoomFactor=c.ImagingZoom;
    if abs(double(si.hRoiManager.scanZoomFactor)-c.ImagingZoom)>1e-8,error('WPImaging:Zoom','Imaging zoom was not applied.');end
    si.hStackManager.enable=false;
    powers=old.powers;powers(1)=c.ImagingPower_pct;si.hBeams.powers=powers;
    si.hChannels.loggingEnable=true;
    if isempty(saveRoot),ctx=wpEnsureDailyExperimentFolder('Create',true);else,ctx=struct('dayDir',saveRoot);end
    raw=fullfile(ctx.dayDir,'raw');logDir=fullfile(ctx.dayDir,'log');
    if ~isfolder(raw),mkdir(raw);end;if ~isfolder(logDir),mkdir(logDir);end
    prefix='channel';
    if isfield(c,'ImagingFilePrefix'),prefix=c.ImagingFilePrefix;end
    stem=[prefix '-' c.RunId '-' phase];
    file=fullfile(logDir,[stem '-' char(datetime('now','Format','HHmmss-SSS')) '-mosaic.mat']);
    manifest=struct('phase',phase,'plan',mosaic,'channelA',plan.A,'channelB',plan.B, ...
        'status','running','captures',{{}},'nativeRuns',{{}},'started',datetime('now'));
    save(file,'manifest');
    try
        groups=wpMosaicVolumeGroups(mosaic);tiles=groups{1};
        checkCancel();
        [captures,trace]=wpCaptureMosaicVolumes(app,plan,mosaic,tiles,phase,raw, ...
            stem,cancelled,@nativeProgress);
        manifest.captures=captures;manifest.nativeRuns={trace};save(file,'manifest');
        manifest.status='completed';manifest.finished=datetime('now');save(file,'manifest');
        clear guard;
    catch ME
        manifest.status='failed';manifest.error=ME.message;save(file,'manifest');clear guard;rethrow(ME);
    end
    function checkCancel()
        wpChannelPause(app,cancelled);
        if cancelled(),error('WPImaging:Cancelled','Mosaic cancelled.');end
    end
    function nativeProgress(r)
        if isfield(r,'checkpoint'),manifest.checkpoint=r.checkpoint;save(file,'manifest');r=rmfield(r,'checkpoint');end
        progress(r);
    end
end
function restoreImaging(app,si,old,previousLock)
    try
        if ~strcmpi(si.acqState,'idle'),si.abort();end
        si.hRoiManager.scanZoomFactor=old.zoom;si.hStackManager.enable=false;
        names=fieldnames(old.stackSettings);
        for k=1:numel(names),si.hStackManager.(names{k})=old.stackSettings.(names{k});end
        si.hStackManager.enable=old.stack;
        si.hChannels.loggingEnable=old.logging;si.hScan2D.logFilePath=old.path;si.hScan2D.logFileStem=old.stem;
        si.hBeams.powers=old.powers;
    catch ME
        warning('WPImaging:Restore','Could not restore an imaging setting: %s',ME.message);
    end
    try si.hScan2D.hBeams{1}.setPowerFraction(0);catch,end
    if isvalid(app)
        setappdata(app.UIFigure,'WPStageScanActive',previousLock);
        if ~previousLock,wpSetChannelPaused(app,false);end
    end
end
