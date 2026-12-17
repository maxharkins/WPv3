function testScanImageZAdapter(scanImageRoot)
% Uses ScanImage's real device base classes and opens only the simulated worker.
    here = fileparts(mfilename('fullpath'));
    addpath(scanImageRoot,here);
    oldConfig = getenv('WAYPOINT_Z_CONFIG');
    restore = onCleanup(@()setenv('WAYPOINT_Z_CONFIG',oldConfig)); %#ok<NASGU>
    setenv('WAYPOINT_Z_CONFIG',fullfile(here,'wpZWorker.simulator.json'));
    % Explicit servicing makes delayed-pipe assertions deterministic: a
    % queued timer callback must not refresh the sample before inspection.
    motor = waypointz.Scientifica('WayPoint Z offline test',false);
    cleanup = onCleanup(@()delete(motor)); %#ok<NASGU>
    assert(motor.initSuccessful,'%s',motor.errorMsg);
    assert(isequal(motor.queryPosition(),[0 0 0]));
    System.Threading.Thread.Sleep(int32(400)); % Age the sample without running timer callbacks.
    motor.requirePosition();
    called = false;
    started = tic;
    motor.moveAsync([NaN NaN 1],@complete);
    returned = toc(started);
    assert(motor.isMoving && ~called);
    motor.moveWaitForFinish();
    assert(called && ~motor.isMoving && motor.queryPosition()*[0;0;1]==1);
    fprintf('Async submission returned in %.1f ms\n',returned*1000);
    motor.move([NaN NaN 1]);
    % A reply buffered while MATLAB callbacks stall must retain its age.
    motor.moveAsync([NaN NaN 1.5]);
    submitted=motor.LastSubmittedMoveID;
    System.Threading.Thread.Sleep(int32(800));
    state=motor.getMoveState();
    assert(state.CompletedID==submitted && state.LastCompletionAge_s>.35, ...
        'Buffered completion was incorrectly marked fresh.');
    assert(state.PositionAge_s<=.35, ...
        'Worker did not produce fresh idle telemetry while MATLAB was blocked.');
    motor.requirePosition(.1);
    state=motor.getMoveState();
    assert(state.PositionAge_s<=.1);
    motor.moveAsync([NaN NaN 0]);
    motor.stop();
    try
        motor.moveWaitForFinish();
        error('WayPointZ:Test','Stopped move reported success');
    catch ME
        assert(strcmp(ME.identifier,'WayPointZ:MoveFailed'),'%s',ME.message);
    end
    motor.deinit();
    assert(~motor.isHomed && ~motor.initSuccessful);
    % Reproduce the reported preflight LIMITS fault. The simulated worker
    % must exit without dispatching ABS; no stop wait/watchdog may follow.
    config=jsondecode(fileread(fullfile(here,'wpZWorker.simulator.json')));
    config.simulateActiveLimit=true;
    tempConfig=[tempname '.json'];
    file=fopen(tempConfig,'w'); fprintf(file,'%s',jsonencode(config)); fclose(file);
    removeConfig=onCleanup(@()delete(tempConfig)); %#ok<NASGU>
    setenv('WAYPOINT_Z_CONFIG',tempConfig); motor.reinit();
    motor.moveAsync([NaN NaN 1]);
    try
        motor.moveWaitForFinish(2);
        error('WayPointZ:Test','Expected limit preflight fault');
    catch ME
        assert(strcmp(ME.identifier,'WayPointZ:MoveFailed'),'%s',ME.message);
    end
    state=motor.getMoveState();
    assert(contains(state.Fault,'(DF)') && state.PendingID==0 && state.StopConfirmed);
    fault=state.Fault;
    motor.stopAndWait(.1); motor.service();
    state=motor.getMoveState();
    assert(strcmp(state.Fault,fault),'Primary limit fault was overwritten.');
    fprintf('ScanImage Z adapter simulator passed\n');

    function complete()
        called = true;
    end
end
