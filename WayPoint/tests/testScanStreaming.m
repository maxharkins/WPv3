function testScanStreaming()
% Real stream scheduler with bounded fake DAQ buffers, multiple devices and pause.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'scanning'),fullfile(root,'tests'));
    events={}; tasks={}; dispatches=[]; pauseRequested=false; pauseInjected=false;
    returnZero=false; shortWrite=false; exhaustReserve=false; cancelOnDispatch=false; dispatchSamples=[];
    r=resource(0); x=resource(1); b=resource(2);
    beam=struct('setPowerFraction',@(value)note(sprintf('beam:%g',value)));
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam);
    guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory; stream.BufferSamples=8; stream.ChunkSamples=3; stream.DarkReserve_s=.004;
    waves={wave(10,false),wave(13,false),wave(8,false)};
    result=stream.run(waves,@service,@dispatch);
    assert(~result.Paused && result.Generated==31 && isequal(dispatches,[2 3]));
    assert(numel(tasks)==2 && all(cellfun(@(t)t.ChannelCreates==1,tasks)));
    assert(tasks{1}.WriteWhileRunning>0 && tasks{2}.WriteWhileRunning>0);
    assert(tasks{1}.Starts==1 && tasks{2}.Starts==1);
    for k=1:3
        rows=result.HardwareLayerStarts(k)+(1:waves{k}.N_beam);
        assert(isequal(tasks{1}.Data(rows,:),waves{k}.Beam_V));
        if k<3
            dark=(result.HardwareLayerEnds(k)+1):result.HardwareLayerStarts(k+1);
            assert(~isempty(dark) && all(tasks{1}.Data(dark,:)==.7));
        end
    end
    assert(result.Generated==31 && all(result.DarkSamples(2:end)>0));
    assert(all(result.DispatchEndOffset_s(2:end)<0));
    assert(~any(endsWith(events,':clear')) && ~any(strcmp(events,'reserve')));
    assert(all(result.DispatchLead_s(2:end)>0));
    dispatches=[];
    stream.run({wave(7,false),wave(9,false)},@service,@dispatch);
    assert(numel(tasks)==2 && tasks{1}.Starts==2 && tasks{1}.ChannelCreates==1);
    assert(~any(endsWith(events,':clear')));
    % Pause restores OFF without clearing tasks, then resume only remaining samples.
    pauseRequested=true; dispatches=[];
    paused=stream.run(waves,@service,@dispatch);
    assert(paused.Paused && paused.Generated>0 && paused.Generated<10 && ~any(endsWith(events,':clear')));
    [remaining,indices]=wpRemainingStreamWaves(waves,paused.Generated);
    assert(isequal(indices,[1 2 3]));
    assert(isequal(remaining{1}.Beam_V(end-(10-paused.Generated)+1:end),waves{1}.Beam_V(paused.Generated+1:end)));
    pauseRequested=false;
    stream.run(remaining,@service,@dispatch);
    assert(numel(tasks)==2 && ~any(endsWith(events,':clear')));
    clear guard;
    assert(sum(endsWith(events,':clear'))==2 && strcmp(events{end},'beam:0'));
    % Combined device uses one retained three-channel task.
    events={}; tasks={}; dispatches=[];
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam); guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory; stream.BufferSamples=8; stream.ChunkSamples=3; stream.DarkReserve_s=.004;
    stream.run({wave(12,true),wave(6,true)},@service,@dispatch);
    assert(numel(tasks)==1 && size(tasks{1}.Data,2)==3 && tasks{1}.Generated>=18);
    clear guard;
    % Cancellation aborts both devices and blanks only through owning cleanup.
    events={}; tasks={};
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam); guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory; stream.BufferSamples=8; stream.ChunkSamples=3; stream.DarkReserve_s=.004;
    caught=false;
    try, stream.run(waves,@cancelDuringOutput,@dispatch);
    catch err, assert(strcmp(err.identifier,'WPStage:Cancelled')); caught=true; end
    assert(caught); clear guard;
    assert(sum(endsWith(events,':clear'))==2 && sum(endsWith(events,':abort'))>=2 && strcmp(events{end},'beam:0'));
    % A wrapper may return zero even when DAQ write position confirms success.
    events={}; tasks={}; returnZero=true;
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam); guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory; stream.BufferSamples=8; stream.ChunkSamples=3; stream.DarkReserve_s=.004;
    result=stream.run({wave(12,false)},@service,@dispatch);
    assert(result.Generated==12 && tasks{2}.Written>=12 && tasks{1}.Written==tasks{2}.Written);
    clear guard;
    % A blocked dispatch must never expose a queued future layer. If all
    % protection is consumed, fail rather than enqueueing that layer.
    events={}; tasks={}; dispatches=[]; returnZero=false; exhaustReserve=true;
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam); guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory;
    stream.BufferSamples=8; stream.ChunkSamples=3; stream.DarkReserve_s=.004;
    caught=false;
    try, stream.run(waves,@service,@dispatch);
    catch err, assert(strcmp(err.identifier,'WPScan:DarkReserveExhausted')); caught=true; end
    assert(caught && isequal(dispatches,2));
    assert(all(tasks{1}.Data(11:end,1)==.7)); clear guard;
    % A pause inside dispatch accounts only for the completed first layer,
    % even though many dark samples have also been generated.
    events={}; tasks={}; exhaustReserve=false; cancelOnDispatch=true;
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam); guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory;
    stream.BufferSamples=8; stream.ChunkSamples=3; stream.DarkReserve_s=.004;
    paused=stream.run(waves,@service,@dispatch);
    assert(paused.Paused && paused.Generated==waves{1}.N_beam);
    [remaining,indices]=wpRemainingStreamWaves(waves,paused.Generated);
    assert(isequal(indices,[2 3]) && isequal(remaining{1},waves{2}));
    clear guard; cancelOnDispatch=false;
    % Fast dispatches progressively reduce the initial 250 ms reserve.
    % A slower call grows it immediately; the learned value survives groups.
    events={}; tasks={}; dispatches=[]; dispatchSamples=[50 50 50 50 110 50];
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam); guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory;
    stream.BufferSamples=512; stream.ChunkSamples=32;
    adaptive=stream.run(repmat({wave(100,false)},1,7),@service,@dispatch);
    assert(adaptive.DarkReserve_s(2)==.25);
    assert(all(diff(adaptive.DarkReserve_s(2:6))<0));
    assert(adaptive.NextDarkReserve_s(6)>adaptive.DarkReserve_s(6));
    assert(adaptive.NextDarkReserve_s(7)<adaptive.DarkReserve_s(7));
    assert(all(adaptive.NextDarkReserve_s(2:end)>=stream.DarkReserveFloor_s));
    dispatchSamples=[];
    learned=stream.LearnedDarkReserve_s;
    reused=stream.run({wave(100,false),wave(100,false)},@service,@dispatch);
    assert(reused.DarkReserve_s(2)==learned && learned<.25);
    clear guard;
    % A genuinely short write must still stop before either task starts.
    events={}; tasks={}; shortWrite=true;
    lease=WPScanAOLease({r,x,b},{[],[],[]},beam); guard=onCleanup(@()lease.close());
    stream=WPScanStream(lease); stream.TaskFactory=@factory; stream.BufferSamples=8; stream.ChunkSamples=3; stream.DarkReserve_s=.004;
    caught=false;
    try, stream.run({wave(12,false)},@service,@dispatch);
    catch err, assert(strcmp(err.identifier,'WPScan:StreamWrite')); caught=true; end
    assert(caught && tasks{1}.Starts==0 && tasks{2}.Starts==0); clear guard;
    fprintf('PASS: streaming uploads during output, shared clock, task reuse, OFF endpoints and pause/resume\n');
    function task=factory(name)
        task=StreamPlaybackTestTask(name,@note); tasks{end+1}=task;
        task.ReturnZero=returnZero; task.ShortWrite=shortWrite;
        if numel(tasks)==2, tasks{1}.Peer=tasks{2}; end
    end
    function dispatch(index)
        assert(tasks{1}.Running);
        % Every queued sample following this layer is dark. No future
        % waveform is allowed into either device before this call returns.
        assert(tasks{1}.Data(end,end)==.7);
        assert(all(tasks{1}.Data(tasks{1}.Generated+1:end,end)==.7));
        dispatches(end+1)=index;
        if ~isempty(dispatchSamples)
            tasks{1}.Generated=tasks{1}.Generated+dispatchSamples(index-1);
        end
        if exhaustReserve, tasks{1}.Generated=tasks{1}.Written; end
        if cancelOnDispatch, error('WPScan:Paused','Pause during dispatch'); end
    end
    function service()
        if pauseRequested && ~pauseInjected && ~isempty(tasks) && tasks{1}.Running && tasks{1}.Generated>=4
            pauseInjected=true; error('WPScan:Paused','test pause');
        end
    end
    function cancelDuringOutput()
        if ~isempty(tasks) && tasks{1}.Running, error('WPStage:Cancelled','test cancellation'); end
    end
    function note(event), events{end+1}=event; end
    function value=resource(channel)
        value=struct('channelID',channel,'isUser',@(~)true,'registerUser',@(~,~)[], ...
            'unreserve',@(~)note('unreserve'),'reserve',@(~)note('reserve'));
    end
end
function w=wave(n,same)
    m=n-double(~same); mask=[false;true(n-2,1);false]; beam=.7+double(mask);
    w=struct('N_beam',n,'N_total',m,'Beam_V',beam,'XY_V',[(1:m)' zeros(m,1)], ...
        'LaserOn',mask,'Fs_Hz',1000,'XYDevice','XY','BeamDevice','Beam', ...
        'SampleClockSource','/Beam/ao/SampleClock','duration_s',n/1000);
    if same, w.BeamDevice='XY'; w.SampleClockSource='/XY/ao/SampleClock'; end
end
