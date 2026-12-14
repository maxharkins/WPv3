function arm()
% Arm the confirmed two-object queue; no motion, homing or exposure.
    app=wpResolveStageApp();design=app.hDesign;motors=app.hSI.hMotors;
    assert(strcmpi(app.hSI.acqState,'idle')&&~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true));
    assert(design.PlanIsCurrent&&numel(design.hScanPlan.Objects)==2);
    profile=wpObjectiveProfile();assert(strcmp(profile.Id,'olympus-10x-030'));
    wpzfix(); % Fresh idle readback; preserves the sample frame and physical limit.
    existing=getappdata(app.UIFigure,'WPGuideQueue');
    if ~isempty(existing)
        for k=1:2,wpGuideForPlan(app,design.hScanPlan.Objects{k});end
        fprintf('Existing guided queue preserved.\n');return;
    end
    expected={'Keplerian_L1_input_150um_pad.stl','Keplerian_L2_output_150um_pad.stl'};
    assert(~isempty(motors.hPtMaxZLimit));
    limit=motors.hPtMaxZLimit.transform(motors.hCSSampleAbsolute);
    relative=motors.hPtMaxZLimit.transform(motors.hCSSampleRelative);
    assert(isfinite(relative.points(3))&&relative.points(3)>=0);
    frame=motors.hCSSampleRelative.toParentAffine;
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    folder=fullfile(root,'build','scan-cache','guided',['split-' char(datetime('now','Format','yyyyMMdd-HHmmss'))]);
    queue=struct([]);
    for k=1:2
        plan=design.hScanPlan.Objects{k};o=plan.DesignObject;
        assert(strcmp(o.Name,expected{k}));bounds=[min(o.Points(:,3)) max(o.Points(:,3))];
        expectedDepth=[-3600,-2850];assert(abs(bounds(1)-expectedDepth(k))<.001&&bounds(2)==0);
        recipe=design.hScene.scanSettings(k,design.DefaultScanSettings);
        assert(recipe.Power_pct==67&&recipe.ScanSpeed_mm_s==80&&recipe.XYResolution_um==.8&&recipe.ZStep_um==2&&recipe.TileOverlap_um==10);
        policy=struct('ArmedDate',char(datetime('today','Format','yyyy-MM-dd')), ...
            'Folder',fullfile(folder,sprintf('object-%d',k)),'SupervisorFolder',folder, ...
            'ObjectiveId',profile.Id,'ZBounds',bounds,'DeepLimitAbsolute',limit.points, ...
            'SampleFrame',frame,'Recipe',recipe,'SceneRevision',design.hScene.Revision, ...
            'MeshDigest',wpStrokeKey([o.Points(:);double(o.Faces(:))]),'Objective',profile, ...
            'FOV_um',plan.Config.FOV_um,'Zoom',plan.Config.Zoom, ...
            'EffectiveDeepLimit_um',min(4000,relative.points(3)));
        if k==1,queue=policy;else,queue(k)=policy;end
        wpValidateGuideZ(queue(k),profile.Id,[plan.Tiles.Z],motors.samplePosition(3),frame,limit.points,queue(k).ArmedDate);
    end
    wpq(); % Export and verify both saved plans before arming.
    for k=1:2,mkdir(queue(k).Folder);end
    policy=struct('Folder',folder,'Objects',queue);
    fid=fopen(fullfile(root,'build','live-scan','guided-job.json'),'w');assert(fid>=0);
    fwrite(fid,jsonencode(policy,'PrettyPrint',true),'char');fclose(fid);
    heartbeat=fullfile(folder,'supervisor-heartbeat.txt');fid=fopen(heartbeat,'w');assert(fid>=0);fprintf(fid,'Armed');fclose(fid);
    setappdata(app.UIFigure,'WPGuideQueue',queue);
    fprintf('GUIDED SPLIT QUEUE ARMED: %s. No movement or exposure.\n',folder);
end
