classdef WPScanStream < handle
% Stream prepared layers with one shared sample clock and persistent NI tasks.
% Only the active layer and beam-off holds are queued; Z dispatch gates the next layer.
    properties
        Lease
        TaskFactory=@(name)dabs.ni.daqmx.Task(name)
        ChunkSamples=32768
        BufferSamples=0
        DarkReserve_s=.25
        DarkReserveFloor_s=.02
    end
    properties (SetAccess=private)
        SampleRate=[]
        SameDevice=[]
        Devices={}
        LearnedDarkReserve_s=[]
    end
    methods
        function obj=WPScanStream(lease), obj.Lease=lease; end
        function result=run(obj,waves,service,dispatch)
            assert(~isempty(waves),'WPScan:Stream','No prepared layers to stream.');
            lengths=cellfun(@(w)double(w.N_beam),waves);
            logicalEnds=cumsum(lengths); first=waves{1}; fs=first.Fs_Hz;
            for k=1:numel(waves)
                w=waves{k};
                assert(w.Fs_Hz==fs && strcmp(w.XYDevice,first.XYDevice) && strcmp(w.BeamDevice,first.BeamDevice), ...
                    'WPScan:StreamConfiguration','All streamed layers must share devices and rate.');
                assert(numel(w.Beam_V)==w.N_beam && size(w.XY_V,1)==w.N_total && ...
                    w.N_beam>=w.N_total && w.N_beam-w.N_total<=1 && w.N_total>=1 && w.N_beam>=2, ...
                    'WPScan:StreamBuffer','Invalid prepared voltage buffer.');
                assert(w.Beam_V(end)==first.Beam_V(end) && ~w.LaserOn(end), ...
                    'WPScan:StreamBlank','Each layer must end at calibrated beam OFF.');
            end
            reserve_s=obj.DarkReserve_s;
            validateattributes(reserve_s,{'numeric'},{'scalar','positive','finite'});
            validateattributes(obj.DarkReserveFloor_s,{'numeric'},{'scalar','positive','finite'});
            if ~isempty(obj.LearnedDarkReserve_s), reserve_s=obj.LearnedDarkReserve_s; end
            obj.configure(first,sum(lengths));
            tasks=obj.Lease.Tasks; master=tasks{1}; same=obj.SameDevice;
            reserve=max(2,ceil(max(reserve_s,obj.DarkReserveFloor_s)*fs));
            capacity=double(obj.BufferSamples);
            if capacity==0, capacity=max(65536,min(2097152,ceil(fs*2))); end
            capacity=max(capacity,reserve+2*obj.ChunkSamples+4);
            for k=1:numel(tasks)
                tasks{k}.cfgOutputBuffer(capacity);
                tasks{k}.set('writeRegenMode','DAQmx_Val_DoNotAllowRegen');
                tasks{k}.set('writeRelativeTo','DAQmx_Val_FirstSample');
                tasks{k}.set('writeOffset',0);
                tasks{k}.control('DAQmx_Val_Task_Commit');
            end
            starts=nan(size(lengths)); ends=starts; starts(1)=0; ends(1)=lengths(1);
            active=1; written=0; generated=0; running=false; started=tic;
            layerObservedStart=0;
            result=struct('Paused',false,'Generated',0,'LayerEnds',logicalEnds, ...
                'DispatchLead_s',nan(size(lengths)), ...
                'DispatchStartOffset_s',nan(size(lengths)), ...
                'DispatchEndOffset_s',nan(size(lengths)), ...
                'DispatchCall_s',nan(size(lengths)), ...
                'DarkSamples',zeros(size(lengths)), ...
                'DarkReserve_s',nan(size(lengths)), ...
                'NextDarkReserve_s',nan(size(lengths)), ...
                'Duration_s',sum(lengths)/fs);
            try
                % Only this layer and calibrated OFF may enter the queue.
                while written<min(capacity,ends(active)+reserve)
                    service(); fill();
                end
                if ~same, tasks{2}.start(); end
                master.start(); running=true; started=tic;
                while true
                    service();
                    generated=counter();
                    if isnan(layerObservedStart) && generated>=starts(active)
                        layerObservedStart=toc(started)-(generated-starts(active))/fs;
                    end
                    fill(); % Give hardware priority over diagnostics.
                    if generated>=ends(active)+double(~same)
                        observed=toc(started);
                        if active==numel(waves)
                            reportLayer(active,observed-layerObservedStart);
                            break;
                        end
                        % Replenish only dark samples before blocking in dispatch.
                        % No next-layer samples are queued until dispatch returns.
                        generated=counter();
                        fillDarkTo(generated+reserve+2);
                        before=counter();
                        available=written-before;
                        if available<reserve, continue; end
                        dispatchClock=tic;
                        usedReserve=reserve;
                        dispatch(active+1);
                        call_s=toc(dispatchClock);
                        after=counter();
                        assert(after<written,'WPScan:DarkReserveExhausted', ...
                            'Z dispatch exhausted the dark reserve; next layer was not queued.');
                        oldEnd=ends(active); oldActive=active;
                        active=active+1; starts(active)=written; ends(active)=written+lengths(active);
                        result.DarkSamples(active)=starts(active)-oldEnd;
                        result.DispatchCall_s(active)=call_s;
                        result.DispatchStartOffset_s(active)=(before-starts(active))/fs;
                        result.DispatchEndOffset_s(active)=(after-starts(active))/fs;
                        result.DispatchLead_s(active)=(starts(active)-after)/fs;
                        % Grow immediately for slower calls; shrink at most 15%
                        % per transition. Include hardware-observed consumption
                        % and retain the estimate across groups/resume.
                        consumed_s=max(call_s,(after-before)/fs);
                        target_s=max([obj.DarkReserveFloor_s,1.25*consumed_s+.01,.85*usedReserve/fs]);
                        reserve=min(capacity-2,max(2,ceil(target_s*fs)));
                        obj.LearnedDarkReserve_s=reserve/fs;
                        result.DarkReserve_s(active)=usedReserve/fs;
                        result.NextDarkReserve_s(active)=reserve/fs;
                        fill(); % Queue next waveform before printing.
                        reportLayer(oldActive,observed-layerObservedStart);
                        layerObservedStart=NaN;
                        w=waves{active};
                        if isfield(w,'TimingTile')
                            fprintf(['Tile %d, layer %d (Z %.3f um): Z dispatch %.6f s; ' ...
                                'queued dark gap %.6f s; remaining dark at return %.6f s; next reserve %.6f s\n'], ...
                                w.TimingTile,w.TimingLayer,w.TimingZ_um,call_s, ...
                                result.DarkSamples(active)/fs,(starts(active)-after)/fs,reserve/fs);
                        end
                    end
                    if isnan(layerObservedStart) && generated>=starts(active)
                        layerObservedStart=toc(started)-(generated-starts(active))/fs;
                    end
                    master.isTaskDone(); % Surface DAQ underruns even in continuous mode.
                    if toc(started)>(sum(lengths)+sum(result.DarkSamples))/fs+30
                        error('WPScan:DAQTimeout','Stream exceeded its playback and transition allowance.');
                    end
                    pause(.001);
                end
                % Only OFF samples follow the final layer, so software stop
                % latency cannot replay exposure. Stop clock before consumer.
                for k=1:numel(tasks), tasks{k}.stop(); end
                obj.Lease.Completed=true; result.Generated=sum(lengths);
            catch err
                if strcmp(err.identifier,'WPScan:Paused')
                    if running, generated=max(generated,counter()); end
                    for k=1:numel(tasks), tasks{k}.stop(); end
                    if running, generated=max(generated,counter()); end
                    % Exclude inserted dark samples from the resume offset.
                    result.Generated=progress(generated); result.Paused=true;
                    obj.Lease.suspend();
                else
                    for k=1:numel(tasks), try, tasks{k}.abort(); catch, end, end
                    rethrow(err);
                end
            end
            result.HardwareLayerStarts=starts; result.HardwareLayerEnds=ends;
            result.Elapsed_s=toc(started);
            function n=counter()
                n=double(master.get('writeTotalSampPerChanGenerated'));
                assert(isscalar(n) && isfinite(n) && n>=0,'WPScan:StreamCounter','Invalid sample count.');
            end
            function n=progress(at)
                n=0;
                for q=1:numel(lengths)
                    if isfinite(starts(q)), n=n+min(lengths(q),max(0,at-starts(q))); end
                end
            end
            function room=space()
                room=double(master.get('writeSpaceAvail'));
                if ~same, room=min(room,double(tasks{2}.get('writeSpaceAvail'))); end
            end
            function fill()
                w=waves{active};
                if written<ends(active)
                    n=min([obj.ChunkSamples,space(),ends(active)-written]);
                    if n>0
                        src=(written-starts(active)+1):(written-starts(active)+n);
                        upload(w.XY_V(min(src,w.N_total),:),w.Beam_V(src));
                    end
                else
                    fillDarkTo(ends(active)+reserve);
                end
            end
            function fillDarkTo(target)
                w=waves{active};
                n=min([max(0,target-written),space()]);
                if n>0
                    upload(repmat(w.XY_V(end,:),n,1),repmat(first.Beam_V(end),n,1));
                end
            end
            function upload(xy,beam)
                n=numel(beam);
                if same
                    count=master.writeAnalogData([xy beam(:)],0,false);
                    verify(master,count,n);
                else
                    count=tasks{2}.writeAnalogData(xy,0,false); verify(tasks{2},count,n);
                    count=master.writeAnalogData(beam(:),0,false); verify(master,count,n);
                end
                if written==0
                    for q=1:numel(tasks), tasks{q}.set('writeRelativeTo','DAQmx_Val_CurrWritePos'); end
                end
                written=written+n;
            end
            function verify(task,count,n)
                if isequal(double(count),double(n)), return; end
                try, position=double(task.get('writeCurrWritePos')); catch, position=NaN; end
                assert(isscalar(position) && position==written+n,'WPScan:StreamWrite', ...
                    'Incomplete upload: requested %d samples, returned %s.',n,mat2str(count));
            end
            function reportLayer(index,elapsed)
                w=waves{index};
                if isfield(w,'TimingTile')
                    fprintf(['Tile %d, layer %d (Z %.3f um): expected %.6f s, ' ...
                        'observed playback %.6f s (MATLAB polling)\n'], ...
                        w.TimingTile,w.TimingLayer,w.TimingZ_um,lengths(index)/fs,elapsed);
                end
            end
        end
        function configure(obj,wave,total)
            lease=obj.Lease; resources=lease.Resources;
            if ~all(lease.Released)
                lease.Beam.setPowerFraction(0); lease.release();
            end
            same=strcmp(wave.XYDevice,wave.BeamDevice);
            if isempty(lease.Tasks)
                master=obj.TaskFactory('WP_StreamBeam'); lease.Tasks{end+1}=master;
                if same
                    master.createAOVoltageChan(wave.BeamDevice,[resources{1}.channelID resources{2}.channelID resources{3}.channelID]);
                else
                    master.createAOVoltageChan(wave.BeamDevice,resources{3}.channelID);
                    slave=obj.TaskFactory('WP_StreamXY'); lease.Tasks{end+1}=slave;
                    slave.createAOVoltageChan(wave.XYDevice,[resources{1}.channelID resources{2}.channelID]);
                end
                obj.SampleRate=wave.Fs_Hz; obj.SameDevice=same; obj.Devices={wave.XYDevice,wave.BeamDevice};
            else
                for k=numel(lease.Tasks):-1:1, lease.Tasks{k}.control('DAQmx_Val_Task_Unreserve'); end
            end
            assert(obj.SampleRate==wave.Fs_Hz && isequal(obj.Devices,{wave.XYDevice,wave.BeamDevice}), ...
                'WPScan:StreamConfiguration','Cannot change output devices/rate during a scan.');
            master=lease.Tasks{1};
            master.cfgSampClkTiming(wave.Fs_Hz,'DAQmx_Val_ContSamps',total+double(~same));
            assert(abs(master.get('sampClkRate')-wave.Fs_Hz)<=1e-9*wave.Fs_Hz, ...
                'WPScan:ClockRate','DAQ coerced the prepared sample rate.');
            if ~same
                lease.Tasks{2}.cfgSampClkTiming(wave.Fs_Hz,'DAQmx_Val_ContSamps',total,wave.SampleClockSource);
            end
            lease.Completed=false;
        end
    end
end
