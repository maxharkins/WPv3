function run=startScanMapping(app,io)
% Execute the current scene plan; no legacy stack/XYZ-stage execution path.
    plan=wpValidatedScanPlan(app);
    plan.Execution.Scanning.OpenLoopMotion=isfield(app.Config.Scanning,'OpenLoopMotion') && app.Config.Scanning.OpenLoopMotion;
    if nargin<2, run=wpExecuteScanPlan(app,plan);
    else, run=wpExecuteScanPlan(app,plan,io); end
end
