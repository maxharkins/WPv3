function io=wpScanImageIO(app,settings,preparing,openLoop)
    if nargin<3, preparing=false; end
    if nargin<4, openLoop=false; end
% ScanImage owns Z, beam and galvos. The worker owns only XY stage motion.
    if ~strcmpi(app.hSI.acqState,'idle')
        error('WPScan:ScanImageBusy','Stop ScanImage acquisition/focus before starting a scan.');
    end
    resources=app.hSI.hResourceStore.hResources; x=[]; y=[];
    for k=1:numel(resources)
        resource=resources{k};
        if isempty(resource) || ~isprop(resource,'name'), continue; end
        name=lower(string(resource.name));
        if contains(name,'x galvo'), x=resource;
        elseif contains(name,'y galvo'), y=resource; end
    end
    if isempty(x) || isempty(y), error('WPScan:Galvos','ScanImage X/Y galvo resources were not found by name.'); end
    beam=app.hSI.hScan2D.hBeams{1};
    [~,~,model]=micronsToDegrees([],[],[],app.Config.ObjectiveId);
    spacing=settings.scan_hatch_spacing_um;
    period=spacing/(settings.scan_speed_mm_s*1000);
    signature=struct('X',x,'Y',y,'Beam',beam,'Model',model, ...
        'BeamLead_s',app.hSI.hScan2D.beamClockDelay, ...
        'XCalibration',calibration(x),'YCalibration',calibration(y), ...
        'BeamCalibration',calibration(beam));
    if preparing
        io=struct('Prepare',@prepare,'Signature',signature);
        return;
    end
    lease=WPScanAOLease({x.hAOControl,y.hAOControl,beam.hAOControl},{x,y,beam},beam);
    z=wpGetZController(app); stream=WPScanStream(lease);
    io=struct('ReadZ',@()z.read(@serviceStage),'MoveZ',@moveZ, ...
        'AwaitZ',@(token,service)z.await(token,service),'StopZ',@()z.stop(), ...
        'Play',@play,'PlayPrepared',@playPrepared,'Close',@closeIO,'Blank',@blank, ...
        'StreamPrepared',@streamPrepared,'ReadFeedback',@feedback);
    function result=streamPrepared(waves,service,dispatch)
        request=z.ActiveToken; control=app.Stage.ControlGeneration;
        result=stream.run(waves,@poll,dispatch);
        function poll()
            service(); wpCheckExposureFaults(app,z,request,control,true);
        end
    end
    function value=feedback()
        state=z.healthy();
        value=struct('XY_um',app.Stage.Position,'Z_um',z.readCached(), ...
            'ZPositionAge_s',state.PositionAge_s);
    end
    function closeIO()
        lease.close();
    end
    function token=moveZ(target)
        move=moveZaxis_fast(app.hSI,target,'Type','absolute','Frame','sample', ...
            'Blocking',false,'QueryBefore',false,'QueryAfter',false,'AssumePosition',openLoop, ...
            'Controller',z,'ServiceFcn',@serviceStage,'Timeout',z.Timeout_s);
        token=move.Token;
    end
    function serviceStage()
        app.Stage.service(); drawnow;
        if app.isCancelled || ~isgraphics(app.UIFigure), error('WPStage:Cancelled','Scan cancelled.'); end
    end
    function wave=prepare(xy,laserOn)
        assert(exist('wpMaskedWaveformNative','file')==3,'WPScan:NativeMissing', ...
            'Build wpMaskedWaveformNative before slicing for playback.');
        wave=wpPlayMaskedPath(x,y,beam,xy,laserOn,spacing,period, ...
            settings.power_pct/100,model,@()[],PrepareOnly=true, ...
            BeamLead_s=signature.BeamLead_s);
    end
    function blank()
        if ~any(lease.Released), beam.setPowerFraction(0); end
        % Every completed prepared buffer ends at calibrated OFF voltage.
    end
    function playPrepared(wave,id,service,beforeOutput)
        play([],[],service,beforeOutput,wave,id);
    end
    function play(xy,laserOn,service,beforeOutput,wave,id)
        if nargin<5, wave=[]; end
        if nargin<6, id=0; end
        authorized=false; request=z.ActiveToken; control=app.Stage.ControlGeneration;
        wpPlayMaskedPath(x,y,beam,xy,laserOn,spacing,period, ...
            settings.power_pct/100,model,@poll, ...
            Lease=lease,WaveformID=id,Prepared=wave,BeforeOutput=@authorize, ...
            BeamLead_s=app.hSI.hScan2D.beamClockDelay);
        function authorize()
            beforeOutput(); request=z.ActiveToken;
            if ~openLoop, z.assertAt(request); end
            authorized=true;
        end
        function poll()
            service();
            if authorized
                wpCheckExposureFaults(app,z,request,control,openLoop);
            else
                if ~strcmpi(app.hSI.acqState,'idle')
                    error('WPScan:ScanImageBusy','ScanImage became active during WayPoint playback.');
                end
                z.healthy();
            end
        end
    end
end

function values=calibration(resource)
    names={'positionLUT','voltsPerDistance','distanceVoltsOffset','travelRange', ...
        'powerFractionLimit','powerFraction2ModulationVoltLut','powerFraction2ModulationVoltLutDefault','outputRange_V'};
    values=struct();
    for k=1:numel(names)
        if isprop(resource,names{k}), values.(names{k})=resource.(names{k}); end
    end
    ao=resource.hAOControl;
    values.Device=ao.hDAQ.name; values.Channel=ao.channelID; values.AORange=ao.outputRange_V;
end
