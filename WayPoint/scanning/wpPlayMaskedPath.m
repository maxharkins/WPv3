function stats=wpPlayMaskedPath(hX,hY,beam,xy,laserOn,spacing,period,power,model,service,options)
% Finite, buffered XY/beam playback using one hardware sample clock.
% When devices differ, beam AO is master and XY consumes its sample clock.
% DAQmx resolves the cross-device route using the installed NI configuration.
% All chunks are uploaded before start; there are no per-jump task restarts.
    arguments
        hX
        hY
        beam
        xy
        laserOn
        spacing
        period
        power (1,1) double {mustBeNonnegative,mustBeFinite}
        model
        service (1,1) function_handle
        options.BeamLead_s (1,1) double {mustBeNonnegative,mustBeFinite} = 1.5e-6
        options.UploadChunkSamples (1,1) double {mustBePositive,mustBeInteger} = 262144
        options.Lease = []
        options.WaveformID = 0
        options.Prepared = []
        options.PrepareOnly (1,1) logical = false
        options.TaskFactory (1,1) function_handle = @(name)dabs.ni.daqmx.Task(name)
        options.BeforeOutput (1,1) function_handle = @()[]
    end
    assert(power<=1,'WPScan:Power','Power must be a fraction in [0,1].');
    resources={hX.hAOControl,hY.hAOControl,beam.hAOControl};
    users={hX,hY,beam};
    if isempty(options.Prepared)
        wave=wpSampleMaskedPath(xy,laserOn,spacing,period,BeamLead_s=options.BeamLead_s);
        [xd,yd]=micronsToDegrees(wave.XY_um(:,1),wave.XY_um(:,2),model);
        assert(all(xd>=hX.travelRange(1)&xd<=hX.travelRange(2)) && ...
            all(yd>=hY.travelRange(1)&yd<=hY.travelRange(2)), ...
            'WPScan:GalvoRange','Path exceeds calibrated galvo travel.');
        voltsXY=[double(hX.position2Volts(xd(:))) double(hY.position2Volts(yd(:)))];
        voltsBeam=double(beam.convertPowerFraction2Volt(power*double(wave.LaserOn))); voltsBeam=voltsBeam(:);
        xyDevice=resources{1}.hDAQ.name; beamDevice=resources{3}.hDAQ.name;
        assert(strcmp(xyDevice,resources{2}.hDAQ.name),'WPScan:DAQ','XY must share one device.');
        sameDevice=strcmp(xyDevice,beamDevice);
        channels=[resources{1}.channelID resources{2}.channelID];
        assert(numel(unique(channels))==2,'WPScan:DAQ','X and Y must use different channels.');
        assert(~sameDevice || ~ismember(resources{3}.channelID,channels),'WPScan:DAQ','Beam and galvos must use different channels.');
        data=[voltsXY voltsBeam];
        for c=1:3
            limits=resources{c}.outputRange_V;
            assert(all(isfinite(data(:,c)) & data(:,c)>=limits(1) & data(:,c)<=limits(2)), ...
                'WPScan:AORange','Calibrated waveform exceeds channel %d AO range.',c);
        end
        stats=rmfield(wave,{'XY_um','LaserOn'});
        stats.N_total=size(voltsXY,1); stats.N_beam=stats.N_total+double(~sameDevice);
        stats.duration_s=stats.N_beam/stats.Fs_Hz;
        stats.XYDevice=xyDevice; stats.BeamDevice=beamDevice;
        stats.SampleClockSource=['/' beamDevice '/ao/SampleClock'];
        clockBeam=voltsBeam;
        if ~sameDevice, clockBeam=[clockBeam;double(beam.convertPowerFraction2Volt(0))]; end
        stats.XY_V=voltsXY; stats.Beam_V=clockBeam;
        stats.LaserOn=[wave.LaserOn;false(double(~sameDevice),1)];
    else
        stats=options.Prepared;
    end
    if options.PrepareOnly, return; end
    voltsXY=stats.XY_V; clockBeam=stats.Beam_V;
    xyDevice=stats.XYDevice; beamDevice=stats.BeamDevice;
    sameDevice=strcmp(xyDevice,beamDevice);
    ownership=options.Lease;
    if isempty(ownership)
        ownership=WPScanAOLease(resources,users,beam);
        cleanup=onCleanup(@()ownership.close()); %#ok<NASGU>
    end
    if ~all(ownership.Released)
        beam.setPowerFraction(0); service(); ownership.release();
    end
    reuse=options.WaveformID>0 && ownership.WaveformID==options.WaveformID && ~isempty(ownership.Tasks);
    N=stats.N_total; Fs=stats.Fs_Hz;
    if reuse
        master=ownership.Tasks{1};
        if ~sameDevice, slave=ownership.Tasks{2}; end
    else
        signature={xyDevice,beamDevice,[resources{1}.channelID resources{2}.channelID resources{3}.channelID]};
        if isempty(ownership.Tasks)
            master=options.TaskFactory(sprintf('WP_MaskedBeam_%d',randi(1e9)));
            ownership.Tasks{end+1}=master;
            if sameDevice
                master.createAOVoltageChan(beamDevice,signature{3});
            else
                master.createAOVoltageChan(beamDevice,resources{3}.channelID);
                slave=options.TaskFactory(sprintf('WP_MaskedXY_%d',randi(1e9)));
                ownership.Tasks{end+1}=slave;
                slave.createAOVoltageChan(xyDevice,signature{3}(1:2));
            end
            ownership.TaskSignature=signature;
        else
            assert(isequal(ownership.TaskSignature,signature),'WPScan:DAQ','Cannot change devices/channels within one AO lease.');
            master=ownership.Tasks{1};
            if ~sameDevice, slave=ownership.Tasks{2}; end
            for k=numel(ownership.Tasks):-1:1, ownership.Tasks{k}.control('DAQmx_Val_Task_Unreserve'); end
        end
        if sameDevice, masterData=[voltsXY clockBeam]; else, masterData=clockBeam; end
        N=stats.N_total; Fs=stats.Fs_Hz;
        master.cfgSampClkTiming(Fs,'DAQmx_Val_FiniteSamps',stats.N_beam);
        actualFs=get(master,'sampClkRate');
        assert(abs(actualFs-Fs)<=1e-9*Fs,'WPScan:ClockRate', ...
            'DAQ coerced %g Hz to %g Hz. Choose a supported sample rate.',Fs,actualFs);
        master.cfgOutputBuffer(stats.N_beam);
        if ~sameDevice
            slave.cfgSampClkTiming(Fs,'DAQmx_Val_FiniteSamps',N,stats.SampleClockSource);
            slave.cfgOutputBuffer(N);
        end
        % Resolve/commit both tasks before allowing any AO task to start.
        for k=1:numel(ownership.Tasks)
            ownership.Tasks{k}.set('writeRelativeTo','DAQmx_Val_FirstSample');
            ownership.Tasks{k}.set('writeOffset',0);
            ownership.Tasks{k}.control('DAQmx_Val_Task_Commit');
        end
        for first=1:options.UploadChunkSamples:stats.N_beam
            last=min(stats.N_beam,first+options.UploadChunkSamples-1);
            master.writeAnalogData(masterData(first:last,:),0,false);
            if ~sameDevice && first<=N
                slave.writeAnalogData(voltsXY(first:min(last,N),:),0,false);
            end
            if first==1
                for k=1:numel(ownership.Tasks), ownership.Tasks{k}.set('writeRelativeTo','DAQmx_Val_CurrWritePos'); end
            end
            drawnow; service();
        end
        ownership.WaveformID=options.WaveformID;
    end
    ownership.Completed=false;
    service();
    options.BeforeOutput();
    service();
    if ~sameDevice, slave.start(); end % arm receiver before clock producer
    started=tic;
    master.start();
    try
        wpWaitForPlayback(master,stats.duration_s,service);
        if ~sameDevice, wpWaitForPlayback(slave,stats.duration_s,service); end
    catch err
        if strcmp(err.identifier,'WPScan:DAQTimeout')
            masterCount=generated(master); slaveCount=NaN;
            if ~sameDevice, slaveCount=generated(slave); end
            detailed=MException('WPScan:DAQTimeout', ...
                ['Finite DAQ playback timed out. Beam/master %s: %g/%d samples; ' ...
                'XY %s: %g/%d samples; shared clock %s.'], ...
                beamDevice,masterCount,stats.N_beam,xyDevice,slaveCount,N,stats.SampleClockSource);
            throw(addCause(detailed,err));
        end
        rethrow(err);
    end
    ownership.Completed=true;
    for k=1:numel(ownership.Tasks), ownership.Tasks{k}.stop(); end
    stats.elapsed_s=toc(started);
end

function count=generated(task)
    count=NaN;
    try
        count=double(get(task,'writeTotalSampPerChanGenerated'));
    catch
        % Diagnostic support must not replace the original timeout.
    end
end
