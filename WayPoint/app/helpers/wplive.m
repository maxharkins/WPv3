function report=wplive()
% Read-only live-session report. Never moves, exposes, or modifies resources.
    app=wpResolveStageApp();si=app.hSI;motors=si.hMotors;
    report=struct('Time',char(datetime('now')),'AcqState',char(si.acqState), ...
        'Objective',wpObjectiveProfile(),'SamplePosition_um',double(motors.samplePosition), ...
        'ScanActive',isequal(getappdata(app.UIFigure,'WPStageScanActive'),true), ...
        'MotorClass',class(motors),'MotorProperties',{properties(motors)},'Backends',{{}});
    report.MaxZStep_um=motors.maxZStep;
    report.SampleFrame=motors.hCSSampleRelative.toParentAffine;
    report.ZLimitPoints=struct('Min',[],'Max',[],'RelativeMin',[],'RelativeMax',[]);
    for side={'Min','Max'}
        point=motors.(['hPt' side{1} 'ZLimit']);
        if ~isempty(point)
            absolute=point.transform(motors.hCSSampleAbsolute);
            report.ZLimitPoints.(side{1})=absolute.points;
            relative=point.transform(motors.hCSSampleRelative);
            report.ZLimitPoints.(['Relative' side{1}])=relative.points;
        end
    end
    report.ZWorkerConfigFile=getenv('WAYPOINT_Z_CONFIG');
    if isfile(report.ZWorkerConfigFile),report.ZWorkerConfig=jsondecode(fileread(report.ZWorkerConfigFile));end
    for k=1:numel(motors.hMotorXYZ)
        resource=motors.hMotorXYZ{k};
        item=struct('Class',class(resource),'Properties',{properties(resource)},'Limits',struct(),'Error',char(resource.errorMsg));
        names=properties(resource);
        for j=1:numel(names)
            if contains(lower(names{j}),'limit')||contains(lower(names{j}),'range')
                try
                    value=resource.(names{j});
                    if isnumeric(value)||islogical(value)||ischar(value)||isstring(value),item.Limits.(names{j})=value;end
                catch
                end
            end
        end
        report.Backends{k}=item;
    end
    design=app.hDesign;
    report.SceneRevision=design.hScene.Revision;report.ObjectCount=numel(design.hScene.Objects);
    report.Objects=cell(1,report.ObjectCount);
    for k=1:report.ObjectCount
        o=design.hScene.Objects{k};
        report.Objects{k}=struct('Name',o.Name,'Kind',o.Kind,'Recipe',design.hScene.scanSettings(k,design.DefaultScanSettings));
        if strcmp(o.Kind,'mesh'),report.Objects{k}.Bounds_um=[min(o.Points,[],1);max(o.Points,[],1)];end
    end
    report.PlanIsCurrent=design.PlanIsCurrent;
    if ~isempty(design.hScanPlan),report.RunStatus=design.RunStatus;end
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    folder=fullfile(root,'build','live-scan');if ~isfolder(folder),mkdir(folder);end
    file=fullfile(folder,'preflight.json');fid=fopen(file,'w');assert(fid>0);guard=onCleanup(@()fclose(fid)); %#ok<NASGU>
    fwrite(fid,jsonencode(report,'PrettyPrint',true),'char');
    fprintf('WP_LIVE_PREFLIGHT_WRITTEN: %s\n',file);
    disp(report.AcqState);disp(report.SamplePosition_um);disp(report.Objective);
end
