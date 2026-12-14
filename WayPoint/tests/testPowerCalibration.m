function testPowerCalibration()
% Shared response survives lens switches and transmission-only imports.
    root=fileparts(fileparts(mfilename('fullpath')));addpath(genpath(root));
    cal=struct('A',2,'omega',pi/200,'phi',0,'D',0.01, ...
        'ObjectiveCalibration',wpObjectiveProfile('olympus-20x-095w'),'powerEfficiency',4);
    state=wpPowerCalibration(cal);
    [down,a]=wpPowerAtPercent(state,50,'olympus-20x-095w');
    assert(abs(down-1010)<1e-9 && abs(a-252.5)<1e-9);
    [down2,b]=wpPowerAtPercent(state,50,'olympus-10x-030');
    assert(down==down2 && isnan(b));
    record=struct('ObjectiveId','olympus-10x-030','Transmission',0.5, ...
        'ReferenceMeasurement',struct(),'MeasuredAt','test');
    state=wpPowerCalibration(struct('TransmissionRecord',record),state);
    [~,b]=wpPowerAtPercent(state,50,'olympus-10x-030');assert(abs(b-505)<1e-9);
    newer=rmfield(cal,{'ObjectiveCalibration','powerEfficiency'});newer.A=4;
    state=wpPowerCalibration(newer,state);
    assert(numel(state.Transmissions)==2 && state.Response.A==4);
    legacy=wpPowerCalibration(newer);
    [~,b]=wpPowerAtPercent(legacy,50,'olympus-20x-095w');assert(isnan(b));
    try
        wpPowerCalibration(struct('modelType','sin2'));
        error('Test:ExpectedFailure','Invalid calibration accepted');
    catch ME
        assert(~strcmp(ME.identifier,'Test:ExpectedFailure'));
    end
    disp('PASS: shared response, lens transmission, legacy import and validation');
end
