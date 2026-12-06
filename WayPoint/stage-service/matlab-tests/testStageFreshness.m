function testStageFreshness(port)
% Readiness reads the native snapshot immediately after blocked MATLAB callbacks.
% Run against a read-only simulated service; this test never requests motion.
    if nargin<1,port=49317;end
    client=WPStageClient('127.0.0.1',port);
    cleanup=onCleanup(@()delete(client)); %#ok<NASGU>
    state=client.waitForFresh(5);
    assert(strcmp(state.config.serial,'SIMULATOR'),'This test requires simulation');
    client.assertReady();
    % Deterministically model callbacks being unable to run during acquisition.
    stop(timerfindall('Name','WP stage receive'));
    stop(timerfindall('Name','WP stage connection'));
    delays=[.8 2.2 .8];
    for k=1:numel(delays)
        busy=tic;while toc(busy)<delays(k),end
        state=client.assertReady(@maintenanceDuringReceive);
        assert(state.valid && isequal(state.moving,false),'Readiness returned invalid state');
    end
    % A live TCP connection must not make genuinely old hardware data fresh.
    listener=System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback,0);
    listener.Start();listenerCleanup=onCleanup(@()listener.Stop()); %#ok<NASGU>
    fake=WPStageClient('127.0.0.1',double(listener.LocalEndpoint.Port));
    fakeCleanup=onCleanup(@()delete(fake)); %#ok<NASGU>
    peer=listener.AcceptTcpClient();peerCleanup=onCleanup(@()peer.Close()); %#ok<NASGU>
    state.sequence=1;state.service_ms=0;state.position_age_ms=2000;state.status_age_ms=2000;
    bytes=uint8([jsonencode(state) newline]);
    stream=peer.GetStream();stream.Write(bytes,0,numel(bytes));
    deadline=tic;while isempty(fieldnames(fake.Latest))&&toc(deadline)<1,pause(.01);end
    failed=false;started=tic;
    try fake.assertReady();catch ME
        failed=strcmp(ME.identifier,'WPStage:Stale') && contains(ME.message,'2000/2000');
    end
    assert(failed && toc(started)<.25,'Genuinely stale data must fail without a catch-up wait');
    peer.Close();
    deadline=tic;while fake.isConnected()&&toc(deadline)<1,pause(.01);end
    failed=false;
    try fake.assertReady();catch ME,failed=strcmp(ME.identifier,'WPStage:Stale');end
    assert(failed,'Disconnected telemetry authorized readiness');
    fprintf('PASS: native snapshot after MATLAB stalls, genuine stale data and disconnect rejection; no motion\n');
    function maintenanceDuringReceive(label)
        if strcmp(label,'stage_pump_decode_begin'),client.serviceTick('maintenance');end
    end
end
