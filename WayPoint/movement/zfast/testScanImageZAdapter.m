function testScanImageZAdapter(scanImageRoot)
% Uses ScanImage's real device base classes and opens only the simulated worker.
    here = fileparts(mfilename('fullpath'));
    addpath(scanImageRoot,here);
    oldConfig = getenv('WAYPOINT_Z_CONFIG');
    restore = onCleanup(@()setenv('WAYPOINT_Z_CONFIG',oldConfig)); %#ok<NASGU>
    setenv('WAYPOINT_Z_CONFIG',fullfile(here,'wpZWorker.simulator.json'));
    motor = waypointz.Scientifica('WayPoint Z offline test');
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
    fprintf('ScanImage Z adapter simulator passed\n');

    function complete()
        called = true;
    end
end
