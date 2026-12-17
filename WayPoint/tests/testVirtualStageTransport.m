function testVirtualStageTransport(port)
% Run against worker/simulator.json. The test does not touch hardware.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'movement','virtualstage'));
    transport=VirtualStageTransport(port,'waypoint-local-simulator-token','StartTimer',false);
    cleanup=onCleanup(@() delete(transport));
    stage=transport.Stage;
    stage.connect();
    waitUntil(@() stage.IsReady,5);
    assert(stage.IsSettled && stage.PositionValid);
    id=stage.moveTo([10 20]);
    result=stage.waitForMove(id,5);
    assert(strcmp(result.Status,'Succeeded'),evalc('disp(result)'));
    assert(strcmp(result.CompletionQuality,'Verified'));
    assert(norm(stage.Position-[10 20])<0.01);
    id=stage.moveBy([-5 3]);
    result=stage.waitForMove(id,5);
    assert(strcmp(result.Status,'Succeeded'));
    assert(norm(stage.Position-[5 23])<0.01);
    id=stage.moveTo([2000 0]);
    result=stage.waitForMove(id,5);
    assert(strcmp(result.Status,'Rejected') && strcmp(result.Code,'SoftLimit'));
    id=stage.moveTo([500 500]);
    waitUntil(@() stage.IsMoving,2);
    stopID=stage.stop();
    result=stage.waitForMove(id,5);
    assert(strcmp(result.Status,'Cancelled'));
    waitUntil(@() ~isempty(stage.getResult(stopID)),3);
    assert(stage.IsSettled);
    % Idle sampling and independent heartbeat keep the cache fresh.
    started=tic;
    while toc(started)<1.2, stage.service(); pause(0.02); end
    assert(stage.IsReady && stage.PositionAge_ms<1000);
    % A long MATLAB pause while stationary must not discard idle ownership.
    generation=stage.ControlGeneration; before=stage.Position;
    pause(3.5); stage.service();
    assert(~stage.IsReady);
    waitUntil(@()stage.IsReady,8);
    assert(stage.ControlGeneration==generation && isequal(stage.Position,before));
    id=stage.moveBy([1 1]); result=stage.waitForMove(id,5);
    assert(strcmp(result.Status,'Succeeded'));
    % MATLAB stops servicing its transport: worker must independently stop
    % motion on lease expiry, then reconnect without replaying the move.
    abandoned=stage.moveTo([900 900]);
    waitUntil(@() stage.IsMoving,2);
    pause(3.5);
    stage.service();
    waitUntil(@() stage.IsReady,8);
    abandonedResult=stage.getResult(abandoned);
    assert(ismember(abandonedResult.Status,{'Cancelled','UnknownOutcome'}));
    assert(norm(stage.Position-[900 900])>1);
    id=stage.disconnect();
    waitUntil(@() ~isempty(stage.getResult(id)),3);
    assert(strcmp(stage.ConnectionState,'Disconnected'),evalc('disp(stage.getResult(id)); disp(stage.State)'));
    stage.connect(); waitUntil(@() stage.IsReady,5);
    fprintf('testVirtualStageTransport passed\n');
    function waitUntil(predicate,seconds)
        started=tic;
        while ~predicate()
            stage.service(); pause(0.01);
            if toc(started)>seconds
                disp(stage.State);
                error('Test:Timeout','Transport condition timed out.');
            end
        end
    end
end
