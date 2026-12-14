function signature=wpWaveformCacheSignature(plan,hx,hy,beam,synced,options)
% Hardware/calibration/timing identity; excludes stage XY and Z placement.
    signature=wpGuidedPrepSignature(plan,hx,hy,beam,synced);
    signature.Version=3;signature.Options=options;
    if ~synced,signature.Config=rmfield(signature.Config,'Power_pct');end
    signature.XOutputRange=hx.hAOControl.outputRange_V;
    signature.YOutputRange=hy.hAOControl.outputRange_V;
    signature.XPark=hx.parkPosition;signature.YPark=hy.parkPosition;
    for name={'positionLUT','voltsPerDistance','distanceVoltsOffset'}
        if isprop(hx,name{1}),signature.(['X_' name{1}])=hx.(name{1});end
        if isprop(hy,name{1}),signature.(['Y_' name{1}])=hy.(name{1});end
    end
    if synced,signature.BeamOutputRange=beam.hAOControl.outputRange_V;end
    sources={'wpChannelLayerPaths','wpContinuousStroke','wpSampleVariableSpeedPath','wpScanSamplePeriod','wpPathArcLength', ...
        'wpStageLocalToScanXY','wpObjectiveProfile','zoom2microns','wpValidateGalvoCoordinates','WPWaveformPreparer', ...
        'dabs.resources.devices.LinearScanner','scanimage.mroi.scannerset.ScannerSet', ...
        'scanimage.mroi.scanners.FastBeam','scanimage.mroi.util.xformPoints'};
    for k=1:numel(sources)
        file=which(sources{k});
        if isfile(file),signature.(matlab.lang.makeValidName(sources{k}))=wpStrokeKey(double(unicode2native(fileread(file),'UTF-8')).');end
    end
    % Include class implementations: a changed scanner mapping cannot reuse AO.
    for name={'XClass','YClass','BeamClass'}
        file=which(signature.(name{1}));
        if isfile(file),signature.([name{1} 'Code'])=wpStrokeKey(double(unicode2native(fileread(file),'UTF-8')).');end
    end
    signature.ScanImage=which('scanimage.mroi.scannerset.GalvoGalvo');
    if isfile(signature.ScanImage)
        signature.ScanImageCode=wpStrokeKey(double(unicode2native(fileread(signature.ScanImage),'UTF-8')).');
    end
end
