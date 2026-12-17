function testVirtualStageRejectedReplay(port)
% Run against tests/xy_rejected_move_simulator.py, never real hardware.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    transport=VirtualStageTransport(port,'waypoint-local-simulator-token','StartTimer',false);
    cleanup=onCleanup(@()delete(transport)); %#ok<NASGU>
    stage=transport.Stage; stage.connect(); waitUntil(@()stage.IsReady,5);
    id=stage.moveTo([10 20]); waitUntil(@()~isempty(stage.getResult(id)),5);
    assert(strcmp(stage.getResult(id).Code,'NotOwner'));
    waitUntil(@()stage.IsReady,8);
    generation=stage.ControlGeneration; position=stage.Position;
    % Replayed, previously observed rejections must be acknowledged without
    % reopening the connection. Stay up longer than a lease period.
    started=tic;
    while toc(started)<4
        stage.service(); pause(.02);
        assert(stage.IsReady && stage.ControlGeneration==generation, ...
            'Historical NotOwner result restarted the ownership handshake.');
        assert(isequal(stage.Position,position),'Rejected move was replayed.');
    end
    id=stage.moveTo([1 2]); result=stage.waitForMove(id,5);
    assert(strcmp(result.Status,'Succeeded'));
    disp('Rejected-result replay transport test passed.');
    function waitUntil(predicate,timeout)
        started=tic;
        while ~predicate()
            stage.service(); pause(.01);
            if toc(started)>timeout
                disp(stage.State.LastError);
                error('Test:Timeout','Ownership recovery did not stabilize.');
            end
        end
    end
end
