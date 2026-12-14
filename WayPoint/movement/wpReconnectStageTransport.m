function info=wpReconnectStageTransport(app)
% Load the V2 socket-race fix while idle; never moves an axis or restarts SI.
    if nargin<1,app=[];end
    app=wpResolveStageApp(app);
    assert(strcmpi(app.hSI.acqState,'idle'),'WPStage:Busy','Stop ScanImage acquisition before reconnecting.');
    assert(~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true), ...
        'WPStage:Busy','Wait for the active WayPoint scan to finish.');
    previous=wpGetStageClient(app);
    state=previous.waitForFresh(5,@()false);
    assert(isequal(state.moving,false)&&isempty(state.active_id), ...
        'WPStage:Busy','Wait for XY motion to finish before reconnecting.');
    clear wpLoadStageTransport
    wpLoadStageTransport();
    wpInitializeStageClient(app);
    client=wpGetStageClient(app);state=client.waitForFresh(10,@()false);
    info=client.connectionInfo();
    assert(strcmp(info.TransportType,'WayPointTransportV2.StageTransportClient'), ...
        'WPStage:OldTransport','The corrected transport is not active; do not begin a scan.');
    assert(isequal(state.moving,false)&&isempty(state.active_id),'WPStage:Busy','Stage is not idle.');
    info.XY_um=state.reported_xy_um;
    disp(info);
    fprintf('PASS: V2 transport active with fresh idle XY; no movement commanded.\n');
end
