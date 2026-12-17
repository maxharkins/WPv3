function run=startScanMapping(app,io)
% Execute the current scene plan; no legacy stack/XYZ-stage execution path.
    plan=app.hScanPlan;
    if ~isstruct(plan) || ~isfield(plan,'Execution')
        error('WPScan:Plan','Select an object and click Slice before scanning.');
    end
    if ~wpScanPlanMatchesSelection(app)
        error('WPScan:SelectionChanged','The prepared plan belongs to another object. Select it or slice the current object.');
    end
    source=plan.Execution.Object;
    index=app.hScene.objectIndex(source.ID);
    if isempty(index) || ~isequaln(app.hScene.hObjects{index},source) || ...
            ~strcmp(app.Config.ObjectiveId,plan.Execution.ObjectiveId) || ...
            ~isequaln(planningSettings(app.Config.Scanning),planningSettings(plan.Execution.Scanning))
        error('WPScan:StalePlan','The object or scanning settings changed. Slice again before scanning.');
    end
    plan.Execution.Scanning.OpenLoopMotion=isfield(app.Config.Scanning,'OpenLoopMotion') && app.Config.Scanning.OpenLoopMotion;
    if nargin<2, run=wpExecuteScanPlan(app,plan);
    else, run=wpExecuteScanPlan(app,plan,io); end
end

function value=planningSettings(value)
    if isfield(value,'OpenLoopMotion'), value=rmfield(value,'OpenLoopMotion'); end
end
