function testMaskedPlayback()
% Exercise calibrated buffers, hardware-clock wiring and cleanup without NI.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    events={}; tasks={}; failure='';
    x=scanner('Dev1',0); y=scanner('Dev1',1);
    beam=struct('hAOControl',resource('Dev2',1), ...
        'convertPowerFraction2Volt',@(p).7+2*p,'setPowerFraction',@(p)note(sprintf('beam:%g',p)));
    model=struct('a1',pi/180,'a3',0,'c2',0);
    args={x,y,beam,[0 0;4 0;7 0;10 0],[1;0;1],1,.001,.5,model,@()[]};
    prepared=wpPlayMaskedPath(args{:},PrepareOnly=true);
    assert(isempty(events) && isempty(tasks));
    assert(all(prepared.Beam_V(~prepared.LaserOn)==.7));
    assert(all(prepared.Beam_V(prepared.LaserOn)==1.7));
    stats=wpPlayMaskedPath(args{:},TaskFactory=@factory,UploadChunkSamples=3);
    assert(numel(tasks)==2 && strcmp(tasks{2}.Clock,'/Dev2/ao/SampleClock'));
    assert(isequal(tasks{1}.Data,prepared.Beam_V) && isequal(tasks{2}.Data,prepared.XY_V));
    assert(stats.N_total==size(tasks{1}.Data,1));
    starts=find(endsWith(events,':start'));
    commits=find(endsWith(events,':DAQmx_Val_Task_Commit'));
    writes=find(endsWith(events,':write'));
    assert(numel(starts)==2 && max([commits writes])<min(starts));
    assert(contains(events{starts(1)},'MaskedXY') && contains(events{starts(2)},'MaskedBeam'));
    assert(strcmp(events{end},'beam:0') && sum(strcmp(events,'reserve'))==3);
    % Route resolution failure never starts output and restores resources.
    events={}; tasks={}; failure='commit';
    mustFail(@()wpPlayMaskedPath(args{:},TaskFactory=@factory),'Test:DAQ');
    assert(~any(endsWith(events,':start')) && sum(strcmp(events,'reserve'))==3);
    assert(strcmp(events{end},'beam:0'));
    % If clock producer fails to start, the armed receiver is still stopped.
    events={}; tasks={}; failure='start';
    mustFail(@()wpPlayMaskedPath(args{:},TaskFactory=@factory),'Test:DAQ');
    assert(any(contains(events,'MaskedXY') & endsWith(events,':stop')));
    assert(strcmp(events{end},'beam:0'));
    % Same-device wiring uses a single three-channel task.
    events={}; tasks={}; failure='';
    beam.hAOControl=resource('Dev1',2); args{3}=beam;
    wpPlayMaskedPath(args{:},TaskFactory=@factory,UploadChunkSamples=3);
    assert(numel(tasks)==1 && isequal(tasks{1}.Data,[prepared.XY_V prepared.Beam_V]));
    disp('Masked playback passed.');
    function s=scanner(device,channel)
        s=struct('hAOControl',resource(device,channel),'travelRange',[-500 500], ...
            'position2Volts',@(p)p*.01);
    end
    function r=resource(device,channel)
        r=struct('hDAQ',struct('name',device),'channelID',channel,'outputRange_V',[-10 10], ...
            'isUser',@(~)true,'registerUser',@(~,~)[], ...
            'unreserve',@(~)note('unreserve'),'reserve',@(~)note('reserve'));
    end
    function task=factory(name)
        task=MaskedPlaybackTestTask(name,@note); tasks{end+1}=task;
        if strcmp(failure,'commit') && contains(name,'MaskedXY')
            task.Fail='DAQmx_Val_Task_Commit';
        elseif strcmp(failure,'start') && contains(name,'MaskedBeam')
            task.Fail='start';
        end
    end
    function note(event), events{end+1}=event; end
end
function mustFail(f,id)
    try
        f(); error('Test:Expected','Expected failure.');
    catch err
        assert(strcmp(err.identifier,id),'Expected %s, got %s: %s',id,err.identifier,err.message);
    end
end
