function run=wpExecuteMosaicPlan(app,plan,io)
% Saved mosaic acquisition sharing the scan coordinator and motion policy.
    assert(~isequal(getappdata(app.UIFigure,'WPScanRunning'),true), ...
        'WPScan:Running','A scan or mosaic is already running.');
    if ~isfield(plan,'Execution'), plan.Execution=struct('Scanning',app.Config.Scanning); end
    if isfield(app.Config,'Scanning') && isfield(app.Config.Scanning,'OpenLoopMotion')
        plan.Execution.Scanning.OpenLoopMotion=app.Config.Scanning.OpenLoopMotion;
    end
    if isfield(plan,'Imaging') && isfield(plan.Imaging,'NativeScanImage') && plan.Imaging.NativeScanImage
        plan.Execution.Scanning.OpenLoopMotion=false; % Native GRABs always start after the XY transfer.
    end
    if nargin<3
        openLoop=isfield(plan.Execution.Scanning,'OpenLoopMotion') && plan.Execution.Scanning.OpenLoopMotion;
        io=wpMosaicScanImageIO(app,openLoop,plan);
    end
    guard=onCleanup(@()closeIO(io));
    assert(isfield(io,'Capture'),'WPMosaic:Capture','Mosaic capture IO is required.');
    plan.AcquisitionKind='mosaic';
    try
        if isfield(plan,'Imaging') && isfield(plan.Imaging,'NativeScanImage') && plan.Imaging.NativeScanImage
            run=wpExecuteMosaicTiles(app,plan,io);
        else
            run=wpExecuteScanPlan(app,plan,io);
        end
        if isfield(io,'Finish'), run.Mosaic=io.Finish(run.Status,run.Error); end
        if isvalid(app) && isgraphics(app.UIFigure), setappdata(app.UIFigure,'WPLastMosaicRun',run); end
    catch err
        status='failed';
        if strcmp(err.identifier,'WPStage:Cancelled'), status='cancelled'; end
        if isfield(io,'Finish'), io.Finish(status,err.message); end
        rethrow(err);
    end
end
function closeIO(io)
    if isfield(io,'Close'), io.Close(); end
end
