classdef WPScanStream < handle
% Stream prepared layers with one shared sample clock and persistent NI tasks.
% A finite hardware count covers the ENTIRE group, never an individual layer:
% this stops exactly at calibrated OFF, without an unbounded continuous tail.
    properties
        Lease
        TaskFactory=@(name)dabs.ni.daqmx.Task(name)
        ChunkSamples=32768
        BufferSamples=0
    end
    properties (SetAccess=private)
        SampleRate=[]
        SameDevice=[]
        Devices={}
    end
    methods
        function obj=WPScanStream(lease), obj.Lease=lease; end
        function result=run(obj,waves,service,dispatch)
            assert(~isempty(waves),'WPScan:Stream','No prepared layers to stream.');
            lengths=cellfun(@(w)double(w.N_beam),waves);
            ends=cumsum(lengths); starts=[0 ends(1:end-1)]; total=ends(end);
            firstWave=waves{1}; fs=firstWave.Fs_Hz;
            for k=1:numel(waves)
                w=waves{k};
                assert(w.Fs_Hz==fs && strcmp(w.XYDevice,firstWave.XYDevice) && strcmp(w.BeamDevice,firstWave.BeamDevice), ...
                    'WPScan:StreamConfiguration','All streamed layers must share devices and sample rate.');
                assert(numel(w.Beam_V)==w.N_beam && size(w.XY_V,1)==w.N_total && ...
                    w.N_beam>=w.N_total && w.N_beam-w.N_total<=1 && w.N_beam>=2, ...
                    'WPScan:StreamBuffer','Invalid prepared voltage buffer.');
                assert(w.Beam_V(end)==firstWave.Beam_V(end) && ~w.LaserOn(end), ...
                    'WPScan:StreamBlank','Each prepared layer must end at calibrated beam OFF.');
            end
            obj.configure(firstWave,total);
            tasks=obj.Lease.Tasks; master=tasks{1}; same=obj.SameDevice;
            if ~same, slave=tasks{2}; end
            masterTotal=total+double(~same);
            capacity=double(obj.BufferSamples);
            if capacity==0, capacity=max(65536,min(2097152,ceil(fs*2))); end
            capacity=max(2,capacity);
            for k=1:numel(tasks)
                tasks{k}.cfgOutputBuffer(capacity);
                tasks{k}.set('writeRegenMode','DAQmx_Val_DoNotAllowRegen');
                tasks{k}.set('writeRelativeTo','DAQmx_Val_FirstSample');
                tasks{k}.set('writeOffset',0);
                tasks{k}.control('DAQmx_Val_Task_Commit');
            end
            written=0; generated=0; dispatched=1; running=false; started=tic;
            reported=0; previousObserved_s=0;
            result=struct('Paused',false,'Generated',0,'LayerEnds',ends, ...
                'DispatchLead_s',nan(1,numel(waves)), ...
                'DispatchStartOffset_s',nan(1,numel(waves)), ...
                'DispatchEndOffset_s',nan(1,numel(waves)), ...
                'DispatchCall_s',nan(1,numel(waves)),'Duration_s',total/fs);
            try
                % Bounded prefill; the remaining data is uploaded during output.
                while written<min(capacity,masterTotal)
                    service(); upload(min([obj.ChunkSamples,capacity-written,masterTotal-written]));
                end
                if ~same, slave.start(); end
                master.start(); running=true; started=tic;
                while true
                    service();
                    generated=double(master.get('writeTotalSampPerChanGenerated'));
                    observed_s=toc(started);
                    assert(isfinite(generated) && generated>=0,'WPScan:StreamCounter','Invalid generated-sample count.');
                    % Upload into free driver-buffer space, never block waiting for it.
                    if written<masterTotal
                        room=double(master.get('writeSpaceAvail'));
                        if ~same && written<total, room=min(room,double(slave.get('writeSpaceAvail'))); end
                        amount=min([obj.ChunkSamples,room,masterTotal-written]);
                        if amount>0, upload(amount); end
                    end
                    % At most one layer of command lookahead; buffer lookahead
                    % may be longer. No Z arrival/readback wait occurs here.
                    while dispatched<numel(waves) && generated>=starts(dispatched) && written>starts(dispatched+1)
                        next=dispatched+1;
                        assert(generated<ends(next),'WPScan:ZDispatchLate','Software servicing missed an entire layer before its Z dispatch.');
                        beforeDispatch=double(master.get('writeTotalSampPerChanGenerated'));
                        dispatchClock=tic;
                        dispatch(next);
                        result.DispatchCall_s(next)=toc(dispatchClock);
                        afterDispatch=double(master.get('writeTotalSampPerChanGenerated'));
                        result.DispatchStartOffset_s(next)=(beforeDispatch-starts(next))/fs;
                        result.DispatchEndOffset_s(next)=(afterDispatch-starts(next))/fs;
                        result.DispatchLead_s(next)=(starts(next)-generated)/fs;
                        w=waves{next};
                        if isfield(w,'TimingTile') && isfield(w,'TimingLayer') && isfield(w,'TimingZ_um')
                            fprintf(['Tile %d, layer %d (Z %.3f um): Z dispatch call %.6f s; ' ...
                                'sample offsets before/after call %+.6f / %+.6f s relative to layer start (negative = before)\n'], ...
                                w.TimingTile,w.TimingLayer,w.TimingZ_um,result.DispatchCall_s(next), ...
                                result.DispatchStartOffset_s(next),result.DispatchEndOffset_s(next));
                        end
                        dispatched=next;
                    end
                    % Observation times include MATLAB polling latency; they are
                    % not hardware timestamps and can span multiple boundaries.
                    firstReported=reported+1;
                    lastObserved=find(ends<=generated,1,'last');
                    while reported<numel(waves) && generated>=ends(reported+1)
                        reported=reported+1; w=waves{reported};
                        if isfield(w,'TimingTile') && isfield(w,'TimingLayer') && isfield(w,'TimingZ_um')
                            if lastObserved>firstReported
                                fprintf(['Tile %d, layer %d (Z %.3f um): expected %.6f s, ' ...
                                    'actual interval unavailable (multiple boundaries observed together)\n'], ...
                                    w.TimingTile,w.TimingLayer,w.TimingZ_um,lengths(reported)/fs);
                            else
                                fprintf(['Tile %d, layer %d (Z %.3f um): expected %.6f s, ' ...
                                    'observed boundary interval %.6f s (MATLAB polling)\n'], ...
                                    w.TimingTile,w.TimingLayer,w.TimingZ_um,lengths(reported)/fs,observed_s-previousObserved_s);
                            end
                        end
                        previousObserved_s=observed_s;
                    end
                    if master.isTaskDone()
                        assert(written==masterTotal && generated>=masterTotal, ...
                            'WPScan:StreamIncomplete','DAQ stopped before the planned stream completed.');
                        if ~same
                            assert(slave.isTaskDone(),'WPScan:StreamClock','XY consumer did not receive the final clock edge.');
                        end
                        break;
                    end
                    if toc(started)>masterTotal/fs+5
                        error('WPScan:DAQTimeout','Stream timed out: generated %g of %g samples.',generated,masterTotal);
                    end
                    pause(.001);
                end
                obj.Lease.Completed=true;
                for k=1:numel(tasks), tasks{k}.stop(); end
                result.Generated=total;
            catch err
                if strcmp(err.identifier,'WPScan:Paused')
                    % Keep task objects while restoring the normal calibrated
                    % OFF output during pause. Resume rebuilds only the buffer.
                    if running, generated=max(generated,double(master.get('writeTotalSampPerChanGenerated'))); end
                    for k=1:numel(tasks), tasks{k}.stop(); end
                    if running, generated=max(generated,double(master.get('writeTotalSampPerChanGenerated'))); end
                    result.Generated=min(total,generated); result.Paused=true;
                    obj.Lease.suspend();
                else
                    rethrow(err); % The owning scan's cleanup clears/blank outputs.
                end
            end
            result.Elapsed_s=toc(started);
            function upload(n)
                first=written+1; last=written+n;
                [xy,beam]=samples(first,last);
                if same
                    count=master.writeAnalogData([xy beam],0,false);
                    verifyWrite(master,count,n,'AO');
                else
                    slaveLast=min(last,total);
                    if first<=slaveLast
                        count=slave.writeAnalogData(xy(1:slaveLast-first+1,:),0,false);
                        verifyWrite(slave,count,slaveLast-first+1,'XY');
                    end
                    count=master.writeAnalogData(beam,0,false);
                    verifyWrite(master,count,n,'beam');
                end
                if written==0
                    for q=1:numel(tasks), tasks{q}.set('writeRelativeTo','DAQmx_Val_CurrWritePos'); end
                end
                written=last;
            end
            function verifyWrite(task,count,expected,label)
                if isequal(double(count),double(expected)), return; end
                % Some ScanImage DAQ wrappers return zero despite a complete
                % write. Accept it only if the DAQ's independent write cursor
                % confirms the exact expected end position.
                try, position=double(task.get('writeCurrWritePos')); catch, position=NaN; end
                if isscalar(position) && position==written+expected, return; end
                error('WPScan:StreamWrite', ...
                    ['Incomplete %s buffer upload: requested %d samples/channel, returned %s; ' ...
                     'offset %d, running %d, configured capacity %d; DAQ write position %s, available space %s, actual capacity %s.'], ...
                    label,expected,mat2str(count),written,running,capacity,mat2str(position), ...
                    diagnostic(task,'writeSpaceAvail'),diagnostic(task,'bufOutputBufSize'));
            end
            function value=diagnostic(task,name)
                try, value=mat2str(task.get(name)); catch, value='unavailable'; end
            end
            function [xy,beam]=samples(first,last)
                xy=zeros(last-first+1,2); beam=repmat(firstWave.Beam_V(end),last-first+1,1);
                at=first;
                while at<=min(last,total)
                    layer=find(ends>=at,1); w=waves{layer}; finish=min(last,ends(layer));
                    source=(at:finish)-starts(layer); destination=(at:finish)-first+1;
                    beam(destination)=w.Beam_V(source);
                    xy(destination,:)=w.XY_V(min(source,w.N_total),:);
                    at=finish+1;
                end
                if last>total, xy(end,:)=waves{end}.XY_V(end,:); end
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
            master.cfgSampClkTiming(wave.Fs_Hz,'DAQmx_Val_FiniteSamps',total+double(~same));
            assert(abs(master.get('sampClkRate')-wave.Fs_Hz)<=1e-9*wave.Fs_Hz, ...
                'WPScan:ClockRate','DAQ coerced the prepared sample rate.');
            if ~same
                lease.Tasks{2}.cfgSampClkTiming(wave.Fs_Hz,'DAQmx_Val_FiniteSamps',total,wave.SampleClockSource);
            end
            lease.Completed=false;
        end
    end
end
