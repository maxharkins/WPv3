function state = wpPowerCalibration(cal, state)
% Import a shared downstream sin^2 response and any identified transmission.
% Legacy files without objective identity contribute only their response.
    if nargin < 2 || isempty(state)
        state = struct('Response', [], 'Transmissions', struct('ObjectiveId',{},'Transmission',{},'ReferenceMeasurement',{},'MeasuredAt',{}));
    end
    if ~isstruct(cal) || ~isscalar(cal)
        error('WPCal:Invalid', 'Calibration must be a scalar struct.');
    end
    if isfield(cal,'TransmissionRecord')
        record=cal.TransmissionRecord;
        if ~isstruct(record) || ~isscalar(record) || ...
                ~all(isfield(record,{'ObjectiveId','Transmission','ReferenceMeasurement','MeasuredAt'}))
            error('WPCal:Invalid','Incomplete transmission record.');
        end
        wpObjectiveProfile(record.ObjectiveId);
        validateattributes(record.Transmission,{'numeric'},{'real','finite','scalar','positive'});
        idx=find(strcmp({state.Transmissions.ObjectiveId},record.ObjectiveId),1);
        if isempty(idx), state.Transmissions(end+1)=record;
        else, state.Transmissions(idx)=record; end
        return;
    end
    fields = {'A','omega','phi','D'};
    for k = 1:numel(fields)
        if ~isfield(cal, fields{k})
            error('WPCal:Invalid', 'Missing response coefficient %s.', fields{k});
        end
        validateattributes(cal.(fields{k}), {'numeric'}, {'real','finite','scalar'});
    end
    if cal.A <= 0 || cal.omega <= 0 || cal.D < 0
        error('WPCal:Invalid', 'Response requires A > 0, omega > 0 and D >= 0.');
    end
    response = cal;
    % Never retain objective-dependent conversions in the shared response.
    remove = {'ObjectiveCalibration','powerEfficiency','referenceMeasurement', ...
        'percentToPowerObjective_W','powerObjective_WToPercent', ...
        'percentToPowerObjective_mW','powerObjective_mWToPercent', ...
        'pcPowerToObjectivePower','objectivePowerToPCPower'};
    for k = 1:numel(remove)
        if isfield(response,remove{k}), response=rmfield(response,remove{k}); end
    end
    state.Response = response;
    if isfield(cal,'ObjectiveCalibration') && isstruct(cal.ObjectiveCalibration) && ...
            isfield(cal.ObjectiveCalibration,'Id') && isfield(cal,'powerEfficiency')
        validateattributes(cal.powerEfficiency, {'numeric'}, {'real','finite','scalar','positive'});
        record = struct('ObjectiveId',cal.ObjectiveCalibration.Id, ...
            'Transmission',1/cal.powerEfficiency,'ReferenceMeasurement',struct(), ...
            'MeasuredAt','');
        if isfield(cal,'referenceMeasurement'), record.ReferenceMeasurement=cal.referenceMeasurement; end
        if isfield(cal,'generatedAt_local'), record.MeasuredAt=cal.generatedAt_local; end
        idx = find(strcmp({state.Transmissions.ObjectiveId},record.ObjectiveId),1);
        if isempty(idx), state.Transmissions(end+1)=record;
        else, state.Transmissions(idx)=record; end
    end
end
