function wparm()
% Arm only today's explicitly authorized 10x job. No movement or exposure.
    app=wpResolveStageApp();assert(strcmpi(app.hSI.acqState,'idle')&&~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true));
    objective=wpObjectiveProfile();assert(strcmp(objective.Id,'olympus-10x-030'));
    motors=app.hSI.hMotors;assert(~isempty(motors.hPtMaxZLimit),'Configured deepest Z limit is required.');
    limit=motors.hPtMaxZLimit.transform(motors.hCSSampleAbsolute);
    relative=motors.hPtMaxZLimit.transform(motors.hCSSampleRelative);
    assert(isfinite(relative.points(3))&&relative.points(3)>=0,'Configured deepest limit does not include the requested Z=0 endpoint.');
    design=app.hDesign;assert(numel(design.hScene.Objects)==1);
    o=design.hScene.Objects{1};assert(strcmp(o.Kind,'mesh'));
    bounds=[min(o.Points(:,3)) max(o.Points(:,3))];assert(max(abs(bounds-[-3550 0]))<1e-3);
    recipe=design.hScene.scanSettings(1,design.DefaultScanSettings);assert(recipe.Power_pct==67,'Expected the explicitly requested 67%% power.');
    previous=getappdata(app.UIFigure,'WPGuideJob');
    if isstruct(previous)&&isfield(previous,'Folder')
        fprintf('Guided job already armed at %s; preserving its recovery checkpoints.\n',previous.Folder);return;
    end
    advanced=getpref('WayPointDesign','Ablation',struct('Zoom',1.3));[fov,zoom]=wpAblationFOV(advanced.Zoom);
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    folder=fullfile(root,'build','scan-cache','guided',char(datetime('now','Format','yyyyMMdd-HHmmss')));mkdir(folder);
    policy=struct('ArmedDate',char(datetime('today','Format','yyyy-MM-dd')),'Folder',folder, ...
        'ObjectiveId',objective.Id,'ZBounds',bounds,'DeepLimitAbsolute',limit.points, ...
        'SampleFrame',motors.hCSSampleRelative.toParentAffine,'Recipe',recipe,'SceneRevision',design.hScene.Revision, ...
        'MeshDigest',wpStrokeKey([o.Points(:);double(o.Faces(:))]),'Objective',objective,'FOV_um',fov,'Zoom',zoom, ...
        'EffectiveDeepLimit_um',min(4000,relative.points(3)));
    setappdata(app.UIFigure,'WPGuideJob',policy);
    heartbeat=fullfile(folder,'supervisor-heartbeat.txt');fh=fopen(heartbeat,'w');assert(fh>0);fprintf(fh,'Armed');fclose(fh);
    file=fullfile(root,'build','live-scan','guided-job.json');fid=fopen(file,'w');assert(fid>0);guard=onCleanup(@()fclose(fid)); %#ok<NASGU>
    fwrite(fid,jsonencode(policy,'PrettyPrint',true),'char');
    fprintf('WP_GUIDED_JOB_ARMED: %s. Physical deepest limit unchanged; job bound +%.2f um. No movement or exposure.\n',folder,policy.EffectiveDeepLimit_um);
end
