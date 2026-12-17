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
    stats=wpPlayMaskedPath(args{:},TaskFactory=@factory,UploadChunkSamples=3,BeforeOutput=@authorize);
    assert(numel(tasks)==2 && strcmp(tasks{2}.Clock,'/Dev2/ao/SampleClock'));
    assert(isequal(tasks{1}.Data,prepared.Beam_V) && isequal(tasks{2}.Data,prepared.XY_V));
    assert(stats.N_beam==size(tasks{1}.Data,1) && stats.N_beam==stats.N_total+1);
    assert(tasks{1}.Data(end)==.7 && tasks{2}.ClockEdges==tasks{2}.Count+1);
    starts=find(endsWith(events,':start'));
    commits=find(endsWith(events,':DAQmx_Val_Task_Commit'));
    writes=find(endsWith(events,':write'));
    assert(numel(starts)==2 && max([commits writes])<min(starts));
    gate=find(strcmp(events,'z-verified'));
    assert(numel(gate)==1 && gate>max(writes) && gate<min(starts));
    assert(contains(events{starts(1)},'MaskedXY') && contains(events{starts(2)},'MaskedBeam'));
    assert(strcmp(events{end},'beam:0') && sum(strcmp(events,'reserve'))==3);
    events={}; tasks={};
    mustFail(@()wpPlayMaskedPath(args{:},TaskFactory=@factory, ...
        BeforeOutput=@()error('WPZ:Stale','Stale Z')),'WPZ:Stale');
    assert(~any(endsWith(events,':start')) && strcmp(events{end},'beam:0'));
    % Route resolution failure never starts output and restores resources.
    events={}; tasks={}; failure='commit';
    mustFail(@()wpPlayMaskedPath(args{:},TaskFactory=@factory),'Test:DAQ');
    assert(~any(endsWith(events,':start')) && sum(strcmp(events,'reserve'))==3);
    assert(strcmp(events{end},'beam:0'));
    % If clock producer fails to start, the armed receiver is still stopped.
    events={}; tasks={}; failure='start';
    mustFail(@()wpPlayMaskedPath(args{:},TaskFactory=@factory),'Test:DAQ');
    assert(any(contains(events,'MaskedXY') & endsWith(events,':abort')));
    assert(strcmp(events{end},'beam:0'));
    % A missing physical clock must still fail, with per-task sample counts.
    events={}; tasks={}; failure='clock';
    err=mustFail(@()wpPlayMaskedPath(args{:},TaskFactory=@factory),'WPScan:DAQTimeout');
    assert(contains(err.message,'XY Dev1: 0/14') && contains(err.message,'/Dev2/ao/SampleClock'));
    assert(any(endsWith(events,':abort')) && ~any(endsWith(events,':stop')));
    % Prepared replay never resamples, recalibrates or recreates tasks.
    events={}; tasks={}; failure='';
    lease=WPScanAOLease({x.hAOControl,y.hAOControl,beam.hAOControl},{x,y,beam},beam);
    invalid=args; invalid{4}=NaN; invalid{5}=[];
    wpPlayMaskedPath(invalid{:},Prepared=prepared,Lease=lease,WaveformID=1,TaskFactory=@factory);
    writesBefore=sum(endsWith(events,':write'));
    wpPlayMaskedPath(invalid{:},Prepared=prepared,Lease=lease,WaveformID=1,TaskFactory=@factory);
    assert(numel(tasks)==2 && sum(endsWith(events,':write'))==writesBefore);
    assert(sum(endsWith(events,':start'))==4 && ~any(strcmp(events,'reserve')));
    % Different waveforms reconfigure/re-upload the same task objects.
    different=prepared; different.Beam_V(2)=.9;
    wpPlayMaskedPath(invalid{:},Prepared=different,Lease=lease,WaveformID=2,TaskFactory=@factory);
    assert(numel(tasks)==2 && ~any(endsWith(events,':clear')));
    assert(isequal(tasks{1}.Data,different.Beam_V));
    lease.close();
    assert(sum(strcmp(events,'reserve'))==3);
    % Same-device wiring uses a single three-channel task.
    events={}; tasks={}; failure='';
    beam.hAOControl=resource('Dev1',2); args{3}=beam;
    wpPlayMaskedPath(args{:},TaskFactory=@factory,UploadChunkSamples=3);
    assert(numel(tasks)==1 && isequal(tasks{1}.Data,[prepared.XY_V prepared.Beam_V(1:end-1)]));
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
        task.OnStart=@()deliverClock(task);
        if strcmp(failure,'commit') && contains(name,'MaskedXY')
            task.Fail='DAQmx_Val_Task_Commit';
        elseif strcmp(failure,'start') && contains(name,'MaskedBeam')
            task.Fail='start';
        end
    end
    function note(event), events{end+1}=event; end
    function authorize(), note('z-verified'); end
    function deliverClock(source)
        if strcmp(failure,'clock'), return; end
        if ~isempty(source.Clock), return; end
        for k=1:numel(tasks)
            if ~isempty(tasks{k}.Clock), tasks{k}.ClockEdges=source.Count; end
        end
    end
end
function err=mustFail(f,id)
    try
        f(); error('Test:Expected','Expected failure.');
    catch err
        assert(strcmp(err.identifier,id),'Expected %s, got %s: %s',id,err.identifier,err.message);
    end
end
