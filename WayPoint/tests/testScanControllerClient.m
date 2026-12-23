function testScanControllerClient(scanPort)
% Against ScanController --serve and StageController using simulation only.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'scanning'),fullfile(root,'app','helpers'));
    assert(~isempty(meta.class.fromName('WPControllerUI')));
    client=WPScanControllerClient(scanPort);
    cleanupClient=onCleanup(@()deleteClient(client)); %#ok<NASGU>
    file=[tempname(fullfile(root,'build','scancontroller')) '.wpjob'];
    cleanup=onCleanup(@()removeJob(file)); %#ok<NASGU>
    waitFor(@()client.Connected);
    plan.Execution.ScanSettings=struct('scan_hatch_spacing_um',1,'scan_speed_mm_s',100);
    plan.Tiles=struct('XY',[10 20],'Z',[30 31], ...
        'PathsXY_um',{{[0 0;2000 0],[0 0;2000 0]}}, ...
        'PathInfo',{{struct('LaserOn',true),struct('LaserOn',true)}});
    wpWriteSimulationJob(plan,file);
    client.startJob(file);
    waitFor(@()state('Running') && ~client.Pending);
    run=client.Snapshot.run; session=client.Snapshot.session;
    client.pause();
    waitFor(@()state('Paused') && ~client.Pending);
    assert(client.Snapshot.completed==0);
    delete(client);
    client=WPScanControllerClient(scanPort);
    cleanupReconnected=onCleanup(@()deleteClient(client)); %#ok<NASGU>
    waitFor(@()client.Connected);
    assert(state('Paused') && client.Snapshot.run==run && strcmp(client.Snapshot.session,session));
    client.resume();
    waitFor(@()state('Running') && ~client.Pending);
    client.cancel();
    waitFor(@()state('Cancelled') && ~client.Pending);
    fprintf('MATLAB async client, saved job, reconnect, pause, resume and cancel passed\n');
    function yes=state(name)
        yes=isfield(client.Snapshot,'state') && strcmp(client.Snapshot.state,name);
    end
    function waitFor(predicate)
        started=tic;
        while ~predicate()
            drawnow; pause(.01);
            if ~isempty(client.LastError), error('WPTest:Client','%s',client.LastError); end
            assert(toc(started)<15,'WPTest:Timeout','Controller client timed out.');
        end
    end
end
function deleteClient(client)
    if ~isempty(client) && isvalid(client), delete(client); end
end
function removeJob(file)
    if isfile(file), delete(file); end
end
