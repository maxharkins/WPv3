function testStageWrites(port)
% Native writes must tolerate nested MATLAB receive/maintenance callbacks.
% Motion is permitted only against the software simulator.
    if nargin<1,port=49321;end
    client=WPStageClient('127.0.0.1',port);
    cleanup=onCleanup(@()delete(client)); %#ok<NASGU>
    state=client.waitForFresh(5);
    assert(strcmp(state.config.serial,'SIMULATOR'),'This test requires simulation');
    initial=state.reported_xy_um(:).';
    submissions=0;
    for k=1:12
        target=initial+[mod(k,2)*10 0];
        id=client.moveAbsolute(target,0,@yieldDuringWrite);
        state=client.waitForMove(id);
        assert(norm(state.reported_xy_um(:).'-target)<=2,'Wrong completion position');
    end
    assert(submissions==12,'Command submission trace was lost');
    fprintf('PASS: native writes with nested receive/maintenance callbacks and confirmed moves\n');
    function yieldDuringWrite(label)
        if strcmp(label,'stage_send_enqueue_return')
            submissions=submissions+1;
            System.GC.Collect();
            client.serviceTick('receive');
            client.serviceTick('maintenance');
            pause(.003);
        end
    end
end
