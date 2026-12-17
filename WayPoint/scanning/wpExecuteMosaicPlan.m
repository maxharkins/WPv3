function run=wpExecuteMosaicPlan(app,plan,io)
% Execute mosaic XY/Z tiles with the same motion policy as line scans.
% IO supplies ReadZ, MoveZ, AwaitZ, StopZ, Blank and Capture.
% Capture(tileIndex,layerIndex,targetZ,service,beforeCapture) must service
% cancellation and call beforeCapture immediately before starting a grab.
    if ~isfield(plan,'Execution'), plan.Execution=struct('Scanning',app.Config.Scanning); end
    if isfield(app.Config,'Scanning') && isfield(app.Config.Scanning,'OpenLoopMotion')
        plan.Execution.Scanning.OpenLoopMotion=app.Config.Scanning.OpenLoopMotion;
    end
    if nargin<3
        openLoop=isfield(plan.Execution.Scanning,'OpenLoopMotion') && plan.Execution.Scanning.OpenLoopMotion;
        io=wpMosaicScanImageIO(app,openLoop);
    end
    assert(isfield(io,'Capture'),'WPMosaic:Capture','Mosaic capture IO is required.');
    plan.AcquisitionKind='mosaic';
    run=wpExecuteScanPlan(app,plan,io);
end
