function report = testStageClient(port,hardwareAuthorized)
% Uses a simulated service by default; actual acquisition is always mocked.
% Real-stage movement requires explicit hardwareAuthorized=true.
    if nargin < 1, port=49306; end
    if nargin < 2, hardwareAuthorized=false; end
    app=StageTestApp(); appGuard=onCleanup(@()delete(app)); %#ok<NASGU>
    wpInitializeStageClient(app,port);
    client=wpGetStageClient(app);
    stop(getappdata(app.UIFigure,'WPStageDisplayTimer')); % Completion cannot depend on UI ticks.
    clientGuard=onCleanup(@()delete(client)); %#ok<NASGU>
    setappdata(app.UIFigure,'WPStageClient',client);
    deadline=tic;
    while ~client.isFresh() && toc(deadline)<5, client.pump(); pause(0.02); end
    assert(client.isFresh(),'Simulated service did not connect: %s',client.LastFault);
    hardware=~strcmp(client.Latest.config.serial,'SIMULATOR');
    assert(~hardware || hardwareAuthorized,'Refusing hardware movement without explicit test authorization');
    initial=client.Latest.reported_xy_um(:).';
    wpRefreshStageDisplay(app,client);
    initialPlot=app.hStage.Plot;
    fullCount=getappdata(app.UIFigure,'WPFullPlotRebuildCount');
    id=movementRequest(app,'stage',[initial+[100 0] 0]);
    assert(isequal(app.hStage.Position(1:2),initial),'Request was mistaken for measured position');
    state=wpWaitForStage(app,id);
    assert(norm(state.reported_xy_um(:).'-initial-[100 0])<=2,'Wrong completion position');
    assert(strcmp(client.result(id).phase,'completed'),'Missing completion event');
    wpRefreshStageDisplay(app,client);
    assert(isequal(initialPlot,app.hStage.Plot),'Telemetry replaced stage graphics object');
    assert(isequal(fullCount,getappdata(app.UIFigure,'WPFullPlotRebuildCount')),'Telemetry rebuilt full scene');
    id=client.moveRelative([-100 0],100); client.waitForMove(id);
    id=client.moveRelative([1000 0],100); pause(0.03); client.stop();
    failed=false;
    try client.waitForMove(id); catch ME, failed=strcmp(ME.identifier,'WPStage:MoveFailed'); end
    assert(failed,'Stopped move was treated as completed');
    deadline=tic;
    while toc(deadline)<2
        client.pump();
        if client.isFresh() && isequal(client.Latest.moving,false) && isempty(client.Latest.active_id), break; end
        pause(0.02);
    end
    id=client.moveAbsolute(initial,100);client.waitForMove(id);
    app.hSI=StageTestSI(client);
    wpRunStageGrabs(app,[initial;initial+[100 0]]);
    assert(app.hSI.Grabs==2,'Finite acquisition sequence did not advance after completion');
    id=client.moveAbsolute(initial,100);client.waitForMove(id);
    % Busy MATLAB must not build an unlimited telemetry backlog. A completed
    % move stays in its event store even with no display timer running.
    id=client.moveRelative([100 0],100);
    busy=tic; while toc(busy)<0.8, value=sqrt(12345); end %#ok<NASGU>
    state=client.waitForMove(id);
    assert(state.valid,'Newest state missing after MATLAB was busy');
    id=client.moveAbsolute(initial,100);client.waitForMove(id);
    assert(isequal(fullCount,getappdata(app.UIFigure,'WPFullPlotRebuildCount')),'Scan movement rebuilt the scene');
    report=struct('passed',true,'hardware',hardware,'actual_acquisition',false, ...
        'initial_um',initial,'final_um',client.Latest.reported_xy_um(:).', ...
        'telemetry_full_rebuilds',0,'display_ms',getappdata(app.UIFigure,'WPLastStageDisplay_ms'), ...
        'outline_ms',getappdata(app.UIFigure,'WPLastStageOutline_ms'), ...
        'completed_moves',client.CompletionCount,'metrics',client.Latest.metrics);
    fprintf('PASS: MATLAB TCP client, completion/settling gate, relative, stop, finite grabs, busy MATLAB, graphics reuse, zero full rebuilds\n');
end
