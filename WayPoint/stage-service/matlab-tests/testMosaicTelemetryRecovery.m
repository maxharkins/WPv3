function testMosaicTelemetryRecovery(port)
% Delayed post-slice telemetry consumes available updates without a recovery wait.
    if nargin<1,port=49328;end
    app=StageTestApp;cleanup=onCleanup(@()delete(app)); %#ok<NASGU>
    app.hSI=ChannelTestSI;
    app.hSI.SliceDoneDelay_s=.8;
    wpInitializeStageClient(app,port);
    client=wpGetStageClient(app);client.waitForFresh(10,@()false);
    assert(strcmp(client.Latest.config.serial,'SIMULATOR'),'Refusing real hardware');
    stop(timerfindall('Name','WP stage receive'));
    stop(timerfindall('Name','WP stage connection'));
    stop(getappdata(app.UIFigure,'WPStageDisplayTimer'));
    p=client.Latest.reported_xy_um(:).';z=wpGetTrackedZ(app);
    plan=wpBuildDesignMosaicPlan([p-[400 300] p+[400 300]],[z z],1.3,.1,0,5);
    plan.Config.PreserveZ=true;
    root=fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'build','mosaic-telemetry-recovery');
    beforeMoves=app.hSI.hMotors.MoveCalls;
    beforeRecovery=client.TelemetryRecoveryCount;
    caught='';
    try wpRunChannelMosaic(app,plan,'delayed',@()false,@(~)[],false,root);
    catch ME,caught=ME.identifier;end
    assert(isempty(caught),'Independent receiver failed during a delayed slice: %s',caught);
    assert(app.hSI.GrabCalls==1 && app.hSI.hMotors.MoveCalls==beforeMoves);
    assert(client.TelemetryRecoveryCount==beforeRecovery,'Post-slice check attempted recovery');
    fprintf('PASS: delayed slice telemetry uses available data without a recovery wait or acquisition replay\n');
end
