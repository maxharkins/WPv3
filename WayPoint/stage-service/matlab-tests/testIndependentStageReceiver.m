function testIndependentStageReceiver(port)
% Native socket servicing must continue with all MATLAB client timers stopped.
    if nargin<1,port=49332;end
    client=WPStageClient('127.0.0.1',port);cleanup=onCleanup(@()delete(client)); %#ok<NASGU>
    state=client.waitForFresh(5);
    assert(strcmp(state.config.serial,'SIMULATOR'),'Refusing hardware motion');
    stop(timerfindall('Name','WP stage receive'));
    stop(timerfindall('Name','WP stage connection'));
    initial=state.reported_xy_um(:).';sequence=state.sequence;recoveries=client.TelemetryRecoveryCount;
    System.Threading.Thread.Sleep(5000);
    started=tic;[fresh,state]=client.isFresh();readElapsed=toc(started);
    assert(fresh && state.sequence>sequence+50,'Native receiver did not maintain current telemetry');
    assert(readElapsed<.25,'Reading latest state waited for network recovery: %g s',readElapsed);
    assert(client.TelemetryRecoveryCount==recoveries,'Blocked MATLAB required a recovery wait');
    % This move lasts longer than the service heartbeat timeout. MATLAB sends
    % nothing until it has finished: ACK, PING and completion reception are native.
    completed=client.CompletionCount;
    id=client.moveAbsolute(initial+[10000 0],0);
    System.Threading.Thread.Sleep(6500);
    started=tic;state=client.waitForMove(id);elapsed=toc(started);
    assert(elapsed<.25 && norm(state.reported_xy_um(:).'-initial-[10000 0])<=2);
    assert(client.CompletionCount==completed+1,'Lost or duplicated completion event');
    id=client.moveAbsolute(initial,0);client.waitForMove(id);
    fprintf('PASS: first read after 5 s MATLAB stall in %.1f ms; native heartbeat and retained completion, no replay\n',1000*readElapsed);
end
