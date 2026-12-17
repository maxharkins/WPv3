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
        options.PrepareOnly (1,1) logical = false
        options.TaskFactory (1,1) function_handle = @(name)dabs.ni.daqmx.Task(name)
    end
    assert(power<=1,'WPScan:Power','Power must be a fraction in [0,1].');
    wave=wpSampleMaskedPath(xy,laserOn,spacing,period,BeamLead_s=options.BeamLead_s);
    [xd,yd]=micronsToDegrees(wave.XY_um(:,1),wave.XY_um(:,2),model);
    assert(all(xd>=hX.travelRange(1)&xd<=hX.travelRange(2)) && ...
        all(yd>=hY.travelRange(1)&yd<=hY.travelRange(2)), ...
        'WPScan:GalvoRange','Path exceeds calibrated galvo travel.');
    voltsXY=double([hX.position2Volts(xd(:)) hY.position2Volts(yd(:))]);
    voltsBeam=double(beam.convertPowerFraction2Volt(power*double(wave.LaserOn)));
    voltsBeam=voltsBeam(:);
    resources={hX.hAOControl,hY.hAOControl,beam.hAOControl};
    users={hX,hY,beam};
    xyDevice=resources{1}.hDAQ.name; beamDevice=resources{3}.hDAQ.name;
    assert(strcmp(xyDevice,resources{2}.hDAQ.name),'WPScan:DAQ','XY must share one device.');
    assert(numel(unique([resources{1}.channelID resources{2}.channelID]))==2, ...
        'WPScan:DAQ','X and Y must use different channels.');
    if strcmp(xyDevice,beamDevice)
        assert(~ismember(resources{3}.channelID,[resources{1}.channelID resources{2}.channelID]), ...
            'WPScan:DAQ','Beam and galvos must use different channels.');
    end
    data=[voltsXY voltsBeam];
    for k=1:3
        limits=resources{k}.outputRange_V;
        assert(all(isfinite(data(:,k)) & data(:,k)>=limits(1) & data(:,k)<=limits(2)), ...
            'WPScan:AORange','Calibrated waveform exceeds channel %d AO range.',k);
    end
    stats=rmfield(wave,{'XY_um','LaserOn'});
    stats.N_total=size(data,1); stats.duration_s=stats.N_total/wave.Fs_Hz;
    stats.XYDevice=xyDevice; stats.BeamDevice=beamDevice;
    stats.SampleClockSource=['/' beamDevice '/ao/SampleClock'];
    if options.PrepareOnly
        stats.XY_V=voltsXY; stats.Beam_V=voltsBeam; stats.LaserOn=wave.LaserOn;
        return;
    end
    ownership=WPScanAOLease(resources,users,beam);
    cleanup=onCleanup(@()ownership.close());
    beam.setPowerFraction(0);
    service();
    ownership.release();
    master=options.TaskFactory(sprintf('WP_MaskedBeam_%d',randi(1e9)));
    ownership.Tasks{end+1}=master;
    sameDevice=strcmp(xyDevice,beamDevice);
    if sameDevice
        master.createAOVoltageChan(beamDevice,[resources{1}.channelID resources{2}.channelID resources{3}.channelID]);
        masterData=data;
    else
        master.createAOVoltageChan(beamDevice,resources{3}.channelID);
        masterData=voltsBeam;
    end
    N=stats.N_total; Fs=wave.Fs_Hz;
    master.cfgSampClkTiming(Fs,'DAQmx_Val_FiniteSamps',N);
    actualFs=get(master,'sampClkRate');
    assert(abs(actualFs-Fs)<=1e-9*Fs,'WPScan:ClockRate', ...
        'DAQ coerced %g Hz to %g Hz. Choose a supported sample rate.',Fs,actualFs);
    master.cfgOutputBuffer(N);
    if ~sameDevice
        slave=options.TaskFactory(sprintf('WP_MaskedXY_%d',randi(1e9)));
        ownership.Tasks{end+1}=slave;
        slave.createAOVoltageChan(xyDevice,[resources{1}.channelID resources{2}.channelID]);
        slave.cfgSampClkTiming(Fs,'DAQmx_Val_FiniteSamps',N,stats.SampleClockSource);
        slave.cfgOutputBuffer(N);
    end
    % Resolve/commit both tasks before allowing any AO task to start.
    for k=1:numel(ownership.Tasks), ownership.Tasks{k}.control('DAQmx_Val_Task_Commit'); end
    for first=1:options.UploadChunkSamples:N
        last=min(N,first+options.UploadChunkSamples-1);
        master.writeAnalogData(masterData(first:last,:),0,false);
        if ~sameDevice, slave.writeAnalogData(voltsXY(first:last,:),0,false); end
        drawnow; service();
    end
    service();
    if ~sameDevice, slave.start(); end % arm receiver before clock producer
    started=tic;
    master.start();
    wpWaitForPlayback(master,stats.duration_s,service);
    if ~sameDevice, wpWaitForPlayback(slave,stats.duration_s,service); end
    stats.elapsed_s=toc(started);
end
