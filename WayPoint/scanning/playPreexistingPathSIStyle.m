function [stats, model, context] = playPreexistingPathSIStyle(hX, hY, x_um, y_um, PDT_s, varargin)
%PLAYPREEXISTINGPATHSISTYLE SI-style arbitrary path playback (galvo-galvo).
%
% Direct calibrated AO for unoptimized XY/software beam playback. Synchronized
% beam and optimized waveforms retain the ScanImage mroi stimulus pipeline.
%
% Required:
%   hX,hY   : galvo handles (dabs.resources.devices.LinearScanner)
%   x_um,y_um : same-length XY path vectors [um]
%   PDT_s   : desired output sample period [s]
%
% Name/Value:
%   'ScanSpeed_mm_s'      ([]) override sample period using path length / samples / speed
%   'BeamWaistDiameter_um' ([]) beam waist diameter [um]
%   'Dot_um'               (0.80) legacy alias for beam waist diameter
%   'OverlapFraction'      (0.50) desired fractional overlap [0..1) for spacing from beam waist
%   'RasterSpacing_um'     ([]) explicit spacing override [um]
%   'Model'                ([]) micronsToDegrees model
%   'LeadIn_s'             (0) lead samples at first point (beam OFF)
%   'TailOut_s'            (0) tail samples at last point (beam OFF)
%   'StartHold_s'          ([]) legacy alias for LeadIn_s
%   'EndHold_s'            ([]) legacy alias for TailOut_s
%   'BeamHandle'           ([]) beam object
%   'PowerFrac'            ([]) beam power fraction during exposed path
%   'BlankSharpTurns'      (true) beam-blank around sharp turns
%   'TurnAngle_deg'        (45) threshold for sharp turn blanking
%   'TurnBlank_s'          (0) blank-pad around each sharp turn [s]
%   'AllowUnsyncedBeam'    (true) allow software-timed beam fallback
%   'PrepositionSoftwareBeam' (false) hold the first AO sample with beam off before exposure
%   'PrepareOnly'          (false) return AO samples and timing without creating a DAQ task
%   'PreparedWaveform'     ([]) use AO samples returned by PrepareOnly
%   'OptimizeAO'           (false) run scanner-set AO optimizer on XY
%   'FastPreparation'      (true) direct calibrated conversion when supported
%   'ParkWhenDone'         (false) park galvos at end

setupClock=tic;
context=[];
lastMark=0;
setupTiming=struct('operation',{},'seconds',{},'ended_s',{});
p = inputParser;
p.addParameter('BeamWaistDiameter_um', [], @(x) isempty(x) || (isnumeric(x) && isscalar(x) && x > 0));
p.addParameter('Dot_um', 0.80, @(x) isnumeric(x) && isscalar(x) && x > 0);
p.addParameter('OverlapFraction', 0.50, @(x) isnumeric(x) && isscalar(x) && isfinite(x) && x >= 0 && x < 1);
p.addParameter('RasterSpacing_um', [], @(x) isempty(x) || (isnumeric(x) && isscalar(x) && x > 0));
p.addParameter('ScanSpeed_mm_s', [], @(x) isempty(x) || (isnumeric(x) && isscalar(x) && isreal(x) && isfinite(x) && x > 0));
p.addParameter('EdgeSpeeds_mm_s', [], @isnumeric);
p.addParameter('Model', [], @(x) true);
p.addParameter('LeadIn_s', 0, @(x) isnumeric(x) && isscalar(x) && x >= 0);
p.addParameter('TailOut_s', 0, @(x) isnumeric(x) && isscalar(x) && x >= 0);
p.addParameter('StartHold_s', [], @(x) isempty(x) || (isnumeric(x) && isscalar(x) && x >= 0));
p.addParameter('EndHold_s', [], @(x) isempty(x) || (isnumeric(x) && isscalar(x) && x >= 0));
p.addParameter('BeamHandle', [], @(x) isempty(x) || isobject(x));
p.addParameter('PowerFrac', [], @(x) isempty(x) || (isnumeric(x) && isscalar(x) && x >= 0 && x <= 1));
p.addParameter('BlankSharpTurns', true, @(x) islogical(x) || ismember(x, [0 1]));
p.addParameter('TurnAngle_deg', 45, @(x) isnumeric(x) && isscalar(x) && x > 0 && x < 180);
p.addParameter('TurnBlank_s', 0, @(x) isnumeric(x) && isscalar(x) && x >= 0);
p.addParameter('AllowUnsyncedBeam', true, @(x) islogical(x) || ismember(x, [0 1]));
p.addParameter('PrepositionSoftwareBeam', false, @(x) isscalar(x) && (islogical(x) || ismember(x, [0 1])));
p.addParameter('BeforeExposure', @()[], @(x) isa(x,'function_handle'));
p.addParameter('OptimizeAO', false, @(x) islogical(x) || ismember(x, [0 1]));
p.addParameter('FastPreparation', true, @islogical);
p.addParameter('ParkWhenDone', false, @(x) islogical(x) || ismember(x, [0 1]));
p.addParameter('PrepareOnly', false, @islogical);
p.addParameter('PreparedWaveform', [], @(x) isempty(x) || isstruct(x));
p.addParameter('ProfileDaqSetup',false,@islogical);
p.addParameter('RunTask',[],@(x)isempty(x)||isa(x,'WPChannelDaqTask'));
p.parse(varargin{:});
mark('galvo_parse_options');

model = p.Results.Model;
waveform = p.Results.PreparedWaveform;
if isempty(waveform)
    [waveform, model] = localPrepareWaveform(hX,hY,x_um,y_um,PDT_s,p.Results);
end
if p.Results.PrepareOnly
    stats = waveform;
    if nargout>2
        context=p.Results;context.Model=model;
        context.ValidatedFieldLimit_um=zoom2microns(1);
        context.Prepare=@localPrepareWaveform;
    end
    return;
end
stats = waveform.stats;
Vao = waveform.Vao;
Fs = stats.Fs_Hz;
N = stats.N_total;
beamMode = stats.beamMode;
bh = p.Results.BeamHandle;
pf = p.Results.PowerFrac;
useBeam = ~isempty(bh) && ~isempty(pf);
doPark = p.Results.ParkWhenDone;
mark('galvo_load_waveform');

runTask=p.Results.RunTask;
driverTiming=[];
driverProfileStatus='disabled';
if ~isempty(runTask)
    assert(strcmp(runTask.Device,waveform.device)&&isequal(runTask.Channels,waveform.channels), ...
        'Prepared waveform does not match the run DAQ channels.');
    tAO=runTask.Task;
    if useBeam,cleanupBeam=onCleanup(@()localSetBeamOff(bh));end %#ok<NASGU>
    mark('galvo_bind_run_task');
else
hAOx = hX.hAOControl;
hAOy = hY.hAOControl;
dev = hAOx.deviceName;
chans = [hAOx.channelID hAOy.channelID];
hAOList = {hAOx hAOy};
hUserList = {hX hY};
if strcmp(beamMode,'synced_ao')
    hAOb = bh.hAOControl;
    chans(end+1) = hAOb.channelID;
    hAOList{end+1} = hAOb;
    hUserList{end+1} = bh;
end
assert(strcmp(hAOy.deviceName,dev)&&isequal(chans,waveform.channels)&&strcmp(dev,waveform.device), ...
    'Prepared waveform does not match the live DAQ channels.');

% Create this cleanup before task/reservation cleanups so it executes last
% (LIFO), after the AO task is stopped and ScanImage owns its resources again.
if useBeam
    cleanupBeam = onCleanup(@() localSetBeamOff(bh)); %#ok<NASGU>
end
mark('galvo_bind_ao_channels');

% Register + unreserve resources for task ownership
didUnreserve = false(1, numel(hAOList));
cleanupReserve = onCleanup(@() localRestoreReservations(hAOList, hUserList, didUnreserve)); %#ok<NASGU>
for k = 1:numel(hAOList)
    hAO = hAOList{k};
    hUser = hUserList{k};
    if ~hAO.isUser(hUser), hAO.registerUser(hUser, 'Control'); end
end
mark('galvo_register_ao_users');
for k = 1:numel(hAOList)
    hAOList{k}.unreserve(hUserList{k});
    didUnreserve(k) = true;
end
mark('galvo_release_scanimage_ao');

% Finite AO playback
import dabs.ni.daqmx.*
probe=[];
if p.Results.ProfileDaqSetup
    profileState=profile('status');
    driverProfileStatus='existing_profile_preserved';
    if strcmp(profileState.ProfilerStatus,'off')
        existing=profile('info');
        if isempty(existing.FunctionTable)
            profile('on','-timer','performance','-nohistory');
            probe=onCleanup(@()profile('off'));
            driverProfileStatus='collected';
        end
    end
    mark('galvo_start_daq_setup_profile');
end
tAO = Task(sprintf('XY_SIStyle_%d', randi(1e6)));
cleanupTask = onCleanup(@() localCleanupTask(tAO)); %#ok<NASGU>
mark('galvo_create_daq_task');
tAO.createAOVoltageChan(dev, chans);
mark('galvo_configure_voltage_channels');
if ~isempty(probe)
    clear probe
    measured=profile('info');
    profile('clear');
    driverTiming=wpDaqSetupProfileLines(measured.FunctionTable);
    if isempty(driverTiming),driverProfileStatus='no_matching_source_lines';end
    mark('galvo_collect_daq_setup_profile');
end
end
positioning_s=0;
positioningWaveform_s=0;
if ~isempty(waveform.positioningVao)
    started=tic;
    bh.setPowerFraction(0);
    mark('positioning_beam_off');
    % Use the exact first exposure voltage and let the galvos settle there
    % while the beam is off. The same task retains the AO channels.
    holdSamples=size(waveform.positioningVao,1);
    positioningWaveform_s=holdSamples/Fs;
    if ~isempty(runTask),tAO.cfgOutputBuffer(holdSamples);end
    tAO.cfgSampClkTiming(Fs,'DAQmx_Val_FiniteSamps',holdSamples);
    mark('positioning_configure_sample_clock');
    tAO.writeAnalogData(waveform.positioningVao,0,false);
    mark('positioning_upload');
    tAO.start();
    tAO.waitUntilTaskDone();
    mark('positioning_start_and_wait');
    tAO.stop();
    tAO.control('DAQmx_Val_Task_Unreserve');
    mark('positioning_stop_and_release');
    tAO.cfgOutputBuffer(N);
    mark('galvo_allocate_exposure_buffer');
    positioning_s=toc(started);
elseif ~isempty(runTask)
    tAO.cfgOutputBuffer(N);
    mark('galvo_allocate_exposure_buffer');
end
tAO.cfgSampClkTiming(Fs, 'DAQmx_Val_FiniteSamps', N);
mark('galvo_configure_exposure_clock');
uploadStarted=tic;
tAO.writeAnalogData(Vao, 0, false);
upload_s=toc(uploadStarted);
mark('galvo_write_exposure_waveform');

p.Results.BeforeExposure();
mark('galvo_before_exposure_callback');
beamEnable_s=0;
if strcmp(beamMode, 'software_fallback')
    beamEnableStarted=tic;
    bh.setPowerFraction(pf);
    beamEnable_s=toc(beamEnableStarted);
end

tic;
tAO.start();
tAO.waitUntilTaskDone();
elapsed_s = toc;

lastMark=toc(setupClock);
if ~isempty(runTask)
    if useBeam,localSetBeamOff(bh);end
    mark('galvo_blank_beam');
    tAO.stop();
    tAO.control('DAQmx_Val_Task_Unreserve');
    mark('galvo_stop_and_uncommit_task');
else
for k = 1:numel(hAOList)
    if didUnreserve(k)
        hAOList{k}.reserve(hUserList{k});
        didUnreserve(k) = false;
    end
end
mark('galvo_restore_scanimage_ao');

if useBeam
    localSetBeamOff(bh);
end

if doPark
    try, hX.park(); end %#ok<TRYNC>
    try, hY.park(); end %#ok<TRYNC>
end
mark('galvo_blank_and_optional_park');
clear cleanupTask
mark('galvo_close_daq_task');
end

stats.elapsed_s = elapsed_s;
stats.upload_s = upload_s;
stats.beamEnable_s = beamEnable_s;
stats.positioning_s = positioning_s;
stats.positioningWaveform_s = positioningWaveform_s;
stats.setupTiming = setupTiming;
stats.driverTiming = driverTiming;
stats.driverProfileStatus = driverProfileStatus;
    function mark(operation)
        ended=toc(setupClock);
        setupTiming(end+1)=struct('operation',operation,'seconds',ended-lastMark,'ended_s',ended);
        lastMark=ended;
    end
end

function [waveform,model] = localPrepareWaveform(hX,hY,x_um,y_um,PDT_s,opts)
preparationClock=tic;
assert(isvector(x_um) && isvector(y_um) && numel(x_um) == numel(y_um), ...
    'x_um and y_um must be same-length vectors.');
assert(numel(x_um) >= 2, 'Path must contain at least two points.');
assert(all(isfinite(x_um)) && all(isfinite(y_um)), 'x_um/y_um must be finite.');
if isfield(opts,'ValidatedFieldLimit_um')
    half=opts.ValidatedFieldLimit_um/2;
    assert(all(abs(x_um)<=half+1e-8)&&all(abs(y_um)<=half+1e-8), ...
        'WPOptics:GalvoField','Coordinates exceed the objective field of view.');
else
    wpValidateGalvoCoordinates(x_um,y_um);
end
assert(isnumeric(PDT_s) && isscalar(PDT_s) && PDT_s > 0, 'PDT_s must be > 0.');

beamWaist_um = opts.Dot_um;
if ~isempty(opts.BeamWaistDiameter_um)
    beamWaist_um = opts.BeamWaistDiameter_um;
end
overlapFrac = opts.OverlapFraction;
if ~isempty(opts.RasterSpacing_um)
    spacing_um_target = opts.RasterSpacing_um;
else
    spacing_um_target = localRasterSpacingFromBeamWaist(beamWaist_um, overlapFrac);
end

model = opts.Model;

% --- Uniform arc-length sample positions at pixel centers (SI-like sampling) ---
samplingClock=tic;
[points,s]=wpPathArcLength([x_um(:) y_um(:)]);
x=points(:,1);y=points(:,2);
L = s(end);
assert(L > 0, 'Zero-length path.');

% ScanImage evaluates the stimulus through interpolation, which requires at
% least two source samples. Short imported G-code segments can be smaller
% than one raster spacing, so never build a one-sample stimulus.
nExpose = max(2, ceil(L / spacing_um_target));
spacing_um_eff = L / nExpose;
if ~isempty(opts.ScanSpeed_mm_s),PDT_s=wpScanSamplePeriod(L,nExpose,opts.ScanSpeed_mm_s);end
Fs = 1 / PDT_s;

lead_s = opts.LeadIn_s;
tail_s = opts.TailOut_s;
if ~isempty(opts.StartHold_s), lead_s = opts.StartHold_s; end
if ~isempty(opts.EndHold_s), tail_s = opts.EndHold_s; end
nLead = round(lead_s * Fs);
nTail = round(tail_s * Fs);

bh = opts.BeamHandle;
pf = opts.PowerFrac;
useBeam = ~isempty(bh) && ~isempty(pf);
doTurnBlank = logical(opts.BlankSharpTurns);
turnAngleDeg = opts.TurnAngle_deg;
turnPadSamples = round(opts.TurnBlank_s * Fs);
allowUnsyncedBeam = logical(opts.AllowUnsyncedBeam);
doOptimizeAO = logical(opts.OptimizeAO);


if ~isempty(opts.EdgeSpeeds_mm_s)
    [xyExpose_um,Fs]=wpSampleVariableSpeedPath([x_um(:) y_um(:)],opts.EdgeSpeeds_mm_s,spacing_um_target);
    nExpose=size(xyExpose_um,1);PDT_s=1/Fs;
    nLead=round(lead_s*Fs);nTail=round(tail_s*Fs);
    xExpose_um=xyExpose_um(:,1);yExpose_um=xyExpose_um(:,2);
else
    sExpose = ((0:nExpose-1)' + 0.5) * spacing_um_eff;
    xyExpose_um = interp1(s, [x y], sExpose, 'linear');
    xExpose_um = xyExpose_um(:,1);yExpose_um = xyExpose_um(:,2);
end

% um -> deg (reference path for scannerset)
samplingSeconds=toc(samplingClock);conversionClock=tic;
[xExpose_deg, yExpose_deg, model] = micronsToDegrees(xExpose_um, yExpose_um, model);
xExpose_deg = xExpose_deg(:);
yExpose_deg = yExpose_deg(:);

% --- Build SI mroi scanner set (same mechanism as arbitrary stimulus generation) ---
synced=useBeam&&isprop(bh,'hAOControl')&&~isempty(bh.hAOControl)&& ...
    strcmp(bh.hAOControl.deviceName,hX.hAOControl.deviceName);
direct=opts.FastPreparation&&~doOptimizeAO&&~synced;
if direct
    % The existing stimulus samples are already on the output clock. The
    % identity scanner transform needs neither another interpolation nor mroi
    % object construction. Preserve the SI stimulus's single-precision cast.
    Vx=double(hX.position2Volts(single(xExpose_deg)));
    Vy=double(hY.position2Volts(single(yExpose_deg)));
    beamMode='none';
    if useBeam
        assert(allowUnsyncedBeam,'WPScan:BeamTiming','Beam and XY use different AO devices.');
        beamMode='software_fallback';
    end
else
assert(exist('scanimage.mroi.scannerset.GalvoGalvo', 'class') == 8, ...
    'ScanImage mroi classes are not on the MATLAB path.');
gx = scanimage.mroi.scanners.Galvo(hX);
gy = scanimage.mroi.scanners.Galvo(hY);
gx.sampleRateHz = Fs;
gy.sampleRateHz = Fs;
gx.flytoTimeSeconds = 0;
gy.flytoTimeSeconds = 0;
gx.flybackTimeSeconds = 0;
gy.flybackTimeSeconds = 0;

fastBeams = scanimage.mroi.scanners.FastBeam.empty();
beamMode = 'none';
if useBeam
    canUseSyncedAO = isprop(bh, 'hAOControl') && ~isempty(bh.hAOControl) ...
        && strcmp(bh.hAOControl.deviceName, hX.hAOControl.deviceName);
    if canUseSyncedAO
        b = scanimage.mroi.scanners.FastBeam(bh);
        b.beamIdx = 1;
        b.siBeamIdx = 1;
        b.powerFraction = pf;
        b.sampleRateHz = Fs;
        b.flybackBlanking = true;
        b.interlaceDecimation = 1;
        b.interlaceOffset = 0;
        b.linePhase = 0;
        b.beamClockDelay = 0;
        b.beamClockExtend = 0;
        fastBeams = b;
        beamMode = 'synced_ao';
    else
        if ~allowUnsyncedBeam
            error(['BeamHandle/PowerFrac supplied but beam AO is not on the XY device (%s). ' ...
                   'Set AllowUnsyncedBeam=true for software-timed fallback.'], hX.hAOControl.deviceName);
        end
        beamMode = 'software_fallback';
    end
end

ss = scanimage.mroi.scannerset.GalvoGalvo( ...
    'CustomSIStyle', gx, gy, fastBeams, scanimage.mroi.scanners.SlowBeam.empty(), ...
    scanimage.mroi.scanners.FastZ.empty(), 1, PDT_s, true, false, 0);
ss.scannerToRefTransform = eye(3);

duration_s = nExpose / Fs;
stimFcn = @(tt, varargin) localStimPath(tt, xExpose_deg, yExpose_deg, Fs); %#ok<NASGU>
sf = scanimage.mroi.scanfield.fields.StimulusField(stimFcn, {}, duration_s, 1, [0 0], [1 1], 0, []);
if useBeam
    sf.powerFractions = pf;
end

[path_FOV, ~] = ss.scanPathStimulusFOV(sf, 0, 0, 0, false, strcmp(beamMode, 'synced_ao'), inf);
ao = ss.pathFovToAo(path_FOV);
Vx = double(ao.G(:,1));
Vy = double(ao.G(:,2));
end
conversionSeconds=toc(conversionClock);

if doOptimizeAO
    aoG_opt = ss.optimizeAO('G', [Vx Vy], [], Fs);
    Vx = double(aoG_opt(:,1));
    Vy = double(aoG_opt(:,2));
end

Vb = [];
if strcmp(beamMode, 'synced_ao')
    Vb = double(ao.B(:,1));
    exposeMask = true(size(Vb));
    if doTurnBlank && numel(Vb) >= 3
        turnMask = localDetectSharpTurns(xExpose_deg, yExpose_deg, turnAngleDeg);
        if turnPadSamples > 0
            turnMask = conv(double(turnMask), double(true(2*turnPadSamples + 1, 1)), 'same') > 0;
        end
        exposeMask(turnMask) = false;
    end
    if nLead > 0 || nTail > 0
        exposeMask = [false(nLead,1); exposeMask; false(nTail,1)];
    end
end

% Lead/tail hold (beam OFF)
if nLead > 0 || nTail > 0
    Vx = [repmat(Vx(1), nLead, 1); Vx; repmat(Vx(end), nTail, 1)];
    Vy = [repmat(Vy(1), nLead, 1); Vy; repmat(Vy(end), nTail, 1)];
    if strcmp(beamMode, 'synced_ao')
        Vb = [zeros(nLead,1); Vb; zeros(nTail,1)];
    end
end
N = numel(Vx);

if strcmp(beamMode, 'synced_ao') && doTurnBlank
    Vb(~exposeMask) = 0;
end

% Optional position-domain safety check (if inverse conversion is available)
if ismethod(hX, 'volts2Position') && ismethod(hY, 'volts2Position')
    trX = hX.travelRange;
    trY = hY.travelRange;
    x_deg_cmd = hX.volts2Position(Vx);
    y_deg_cmd = hY.volts2Position(Vy);
    assert(all(x_deg_cmd >= trX(1) & x_deg_cmd <= trX(2)), ...
        'X exceeds travelRange [%g,%g] deg', trX(1), trX(2));
    assert(all(y_deg_cmd >= trY(1) & y_deg_cmd <= trY(2)), ...
        'Y exceeds travelRange [%g,%g] deg', trY(1), trY(2));
end

hAOx = hX.hAOControl;
hAOy = hY.hAOControl;
assert(strcmp(hAOx.deviceName, hAOy.deviceName), 'X and Y must share the same NI device.');


rx = hAOx.outputRange_V;
ry = hAOy.outputRange_V;
assert(all(Vx >= rx(1) & Vx <= rx(2)), 'X waveform exceeds AO range [%g,%g] V.', rx(1), rx(2));
assert(all(Vy >= ry(1) & Vy <= ry(2)), 'Y waveform exceeds AO range [%g,%g] V.', ry(1), ry(2));

Vao = [Vx Vy];
channels = [hAOx.channelID hAOy.channelID];
if strcmp(beamMode,'synced_ao')
    assert(strcmp(bh.hAOControl.deviceName,hAOx.deviceName),'Beam must share the XY DAQ device.');
    rb = bh.hAOControl.outputRange_V;
    assert(all(Vb >= rb(1) & Vb <= rb(2)), 'Beam waveform exceeds AO range [%g,%g] V.', rb(1), rb(2));
    Vao(:,end+1) = Vb;
    channels(end+1) = bh.hAOControl.channelID;
end

% dabs.ni.daqmx.Task/writeAnalogData requires double-precision data.
Vao = double(Vao);

stats = struct( ...
    'ScanSpeed_mm_s', spacing_um_eff/PDT_s/1000, ...
    'DTI500nm_ms', .5/(spacing_um_eff/PDT_s/1000), ...
    'traversalDuration_s', nExpose*PDT_s, ...
    'Fs_Hz', Fs, ...
    'N_total', N, ...
    'duration_s', N / Fs, ...
    'totalLength_um', L, ...
    'overlapFraction', overlapFrac, ...
    'spacingTarget_um', spacing_um_target, ...
    'spacingEffective_um', spacing_um_eff, ...
    'speedEffective_um_s', spacing_um_eff / PDT_s, ...
    'beamMode', beamMode, ...
    'turnBlanking', logical(doTurnBlank), ...
    'turnBlankPadSamples', turnPadSamples);
if ~isempty(opts.EdgeSpeeds_mm_s)
    stats.EdgeSpeeds_mm_s=opts.EdgeSpeeds_mm_s;
    stats.ScanSpeed_mm_s=min(opts.EdgeSpeeds_mm_s);
    stats.ConnectorSpeed_mm_s=max(opts.EdgeSpeeds_mm_s);
    stats.DTI500nm_ms=.5/stats.ScanSpeed_mm_s;
end
positioningVao=[];
if strcmp(beamMode,'software_fallback')&&opts.PrepositionSoftwareBeam
    positioningVao=repmat(Vao(1,:),max(2,ceil(.002*Fs)),1);
end
waveform = struct('Vao',Vao,'positioningVao',positioningVao,'stats',stats, ...
    'device',hAOx.deviceName,'channels',channels);
waveform.stats.preparationTiming=struct('Sampling_s',samplingSeconds, ...
    'Conversion_s',conversionSeconds,'Total_s',toc(preparationClock),'Direct',direct);
end

function [xx, yy] = localStimPath(tt, x, y, Fs)
    t = tt(:);
    if numel(x) == 1
        % Defensive fallback for callers/models that provide one point.
        xx = repmat(x(1), size(t));
        yy = repmat(y(1), size(t));
        return;
    end
    tx = (0:numel(x)-1)' / Fs;
    xy = interp1(tx, [x y], t, 'linear', 'extrap');
    xx = xy(:,1);
    yy = xy(:,2);
end

function spacing_um = localRasterSpacingFromBeamWaist(beamWaist_um, overlapFrac)
    if exist('wpRasterSpacingFromBeamWaist', 'file') == 2
        spacing_um = wpRasterSpacingFromBeamWaist(beamWaist_um, overlapFrac);
    else
        spacing_um = beamWaist_um * (1 - overlapFrac);
    end
    validateattributes(spacing_um, {'numeric'}, {'scalar', 'real', 'positive', 'finite'});
end

function turnMask = localDetectSharpTurns(x, y, turnAngleDeg)
    n = numel(x);
    turnMask = false(n, 1);
    if n < 3
        return;
    end
    v1x = x(2:end-1) - x(1:end-2);
    v1y = y(2:end-1) - y(1:end-2);
    v2x = x(3:end)   - x(2:end-1);
    v2y = y(3:end)   - y(2:end-1);
    n1 = hypot(v1x, v1y);
    n2 = hypot(v2x, v2y);
    good = n1 > 0 & n2 > 0;
    dotp = ones(size(v1x));
    dotp(good) = (v1x(good).*v2x(good) + v1y(good).*v2y(good)) ./ (n1(good).*n2(good));
    dotp = min(max(dotp, -1), 1);
    ang = acosd(dotp);
    turnMask(2:end-1) = ang >= turnAngleDeg;
end

function localRestoreReservations(hAOList, hUserList, didUnreserve)
    for k = 1:numel(hAOList)
        if didUnreserve(k)
            try, hAOList{k}.reserve(hUserList{k}); catch, end %#ok<TRYNC>
        end
    end
end

function localCleanupTask(tTask)
    if isempty(tTask) || ~isvalid(tTask), return; end
    try, tTask.stop();  end %#ok<TRYNC>
    try, tTask.clear(); end %#ok<TRYNC>
end

function localSetBeamOff(beamHandle)
    if isempty(beamHandle)
        return;
    end
    try
        beamHandle.setPowerFraction(0);
    catch
        % Best effort during error/interrupt cleanup.
    end
end
