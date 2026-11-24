function result = wpRunChannelPlan(app,plan,cancelled,progress,withinWorkflow)
    if nargin<5,withinWorkflow=false;end
% Real hardware adapter; called only by the explicit Start ablation action.
    if ~strcmpi(app.hSI.acqState,'idle'), error('WPChannel:Busy','ScanImage must be idle.'); end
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
    allZ=[plan.Tiles.Z];
    if any(abs(allZ-zNow)>=800), error('WPChannel:ZGuard','Channel Z range exceeds the existing 800 um move guard.'); end
    ctx=wpEnsureDailyExperimentFolder('Create',true);
    logDir=fullfile(ctx.dayDir,'log'); if ~isfolder(logDir), mkdir(logDir); end
    file=fullfile(logDir,['channel-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '.mat']);
    result=wpNewChannelRunRecord(plan);
    result.ZPositionSource='ScanImage queried zeroed samplePosition(3); WP cache synchronized';
    save(file,'result');
    setappdata(app.UIFigure,'WPStageScanActive',true);
    guard=onCleanup(@()finishChannel(app,beam,previousLock));
    model=[];layerZ=[];
    ops=struct('blank',@blank,'moveXY',@moveXY,'moveZ',@moveZ, ...
        'assertXY',@(xy)wpAssertStageAt(app,xy),'expose',@expose,'pause',@()wpChannelPause(app,cancelled));
    result.run=wpExecuteChannelPlan(plan,ops,cancelled,@report);
    result.status='completed'; result.finished=datetime('now'); save(file,'result');
    function blank(), beam.setPowerFraction(0); end
    function moveXY(xy)
        [~,id]=wpMoveStageRecover(app,xy,cancelled);
        app.hStage.Position(1:2)=client.Latest.reported_xy_um(:).';
        result.xyMoves(end+1)=struct('target_um',xy,'reported_um',app.hStage.Position(1:2), ...
            'session',client.Latest.session,'moveId',id,'time',datetime('now'));
        save(file,'result');
    end
    function moveZ(z)
        actual=wpMoveTrackedZ(app,z);
        layerZ=z;
        result.zMoves(end+1)=struct('target_um',z,'reported_um',actual,'time',datetime('now'));
        save(file,'result');
    end
    function expose(seg)
        if abs(double(app.hSI.hRoiManager.scanZoomFactor)-plan.Config.Zoom)>1e-9
            error('WPChannel:ZoomChanged','ScanImage zoom changed during the channel run.');
        end
        % Manual Z changes between finite chunks do not abandon the run.
        % Return to the planned layer while blanked, then verify readback.
        if ~isempty(layerZ)&&abs(wpGetTrackedZ(app)-layerZ)>.1
            blank();moveZ(layerZ);
        end
        [~,model]=playPreexistingPathSIStyle(hx,hy,seg(:,1),seg(:,2),plan.Config.Dwell_s, ...
            'Model',model, ...
            'BeamWaistDiameter_um',plan.Config.BeamWaist_um, ...
            'OverlapFraction',plan.Config.BeamOverlap,'BeamHandle',beam, ...
            'PowerFrac',plan.Config.Power_pct/100,'AllowUnsyncedBeam',plan.Config.AllowUnsyncedBeam, ...
            'LeadIn_s',0.002,'TailOut_s',0.002,'ParkWhenDone',false);
    end
    function report(r)
        result.progress=r; result.status=r.status; save(file,'result'); progress(r); drawnow;
    end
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
