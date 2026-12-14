function signature=wpGuidedPrepSignature(plan,hx,hy,beam,synced)
% Read-only signature of the math and outputs used by a run-local cache.
    signature=struct('Config',plan.Config,'Objective',wpObjectiveProfile(), ...
        'XClass',class(hx),'YClass',class(hy),'BeamClass',class(beam), ...
        'XDevice',hx.hAOControl.deviceName,'XChannel',hx.hAOControl.channelID, ...
        'YDevice',hy.hAOControl.deviceName,'YChannel',hy.hAOControl.channelID, ...
        'XRange',hx.travelRange,'YRange',hy.travelRange,'SyncedBeam',synced);
    signature.XCalibration=hx.position2Volts(linspace(hx.travelRange(1),hx.travelRange(2),17));
    signature.YCalibration=hy.position2Volts(linspace(hy.travelRange(1),hy.travelRange(2),17));
    if synced,signature.BeamCalibration=beam.convertPowerFraction2Volt([0 plan.Config.Power_pct/100]);end
    signature.WaveformCode=wpStrokeKey(double(unicode2native(fileread(which('playPreexistingPathSIStyle')),'UTF-8')).');
    signature.PreparerCode=wpStrokeKey(double(unicode2native(fileread(which('WPWaveformPreparer')),'UTF-8')).');
    signature.VariableSpeedCode=wpStrokeKey(double(unicode2native(fileread(which('wpSampleVariableSpeedPath')),'UTF-8')).');
    signature.OpticalCode=wpStrokeKey(double(unicode2native(fileread(which('micronsToDegrees')),'UTF-8')).');
end
