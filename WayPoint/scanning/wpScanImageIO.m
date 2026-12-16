function io=wpScanImageIO(app,settings)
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
    io=struct('ReadZ',@()getZaxis_fast(app.hSI,'Query',true), ...
        'MoveZ',@moveZ,'Play',@play,'Blank',@()beam.setPowerFraction(0));
    function actual=moveZ(target)
        out=moveZaxis_fast(app.hSI,target,'Type','absolute','QueryBefore',true,'QueryAfter',true,'Blocking',true);
        actual=out.zAfter;
    end
    function play(xy,laserOn,service)
        playPreexistingPathSIStyle(x,y,xy(:,1),xy(:,2),period, ...
            'RasterSpacing_um',spacing,'BeamHandle',beam,'Model',model, ...
            'PowerFrac',double(laserOn)*settings.power_pct/100, ...
            'ServiceFcn',service);
    end
end
