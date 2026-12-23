function report=wpInspectControllerTiming(captureFile)
% Read captured timing and registered ScanImage DAQ task settings.
% Never creates, configures, commits, starts or stops a DAQ task.
% Configured rates/routes are not measurements of physical timing or blanking.
    if nargin<1
        root=fileparts(fileparts(mfilename('fullpath')));
        captureFile=fullfile(root,'native','scancontroller','machine-session-xy.local.json');
    end
    capture=jsondecode(fileread(captureFile));
    settings=capture.ScanSettings;
    rate=settings.scan_speed_mm_s*1000/settings.scan_hatch_spacing_um;
    report=struct('CaptureFile',char(captureFile),'RequestedRateHz',rate, ...
        'RequestedPeriod_us',1e6/rate,'RequestedBeamLead_us',capture.Outputs.BeamLead_s*1e6, ...
        'BeamLeadFrames',floor(capture.Outputs.BeamLead_s*rate+.5), ...
        'PhysicalTimingVerified',false,'Tasks',struct('Name',{},'Settings',{},'Unavailable',{}));
    fprintf('Captured request: %.12g Hz, %.12g us/frame\n',rate,1e6/rate);
    fprintf('Beam lead request: %.12g us -> %d frames\n',report.RequestedBeamLead_us,report.BeamLeadFrames);
    fields={'sampClkRate','sampClkSrc','sampClkActiveEdge','sampClkTimebaseSrc', ...
        'sampClkTimebaseRate','sampClkTimebaseDiv','startTrigType','digEdgeStartTrigSrc'};
    if isempty(meta.class.fromName('dabs.ni.daqmx.Task'))
        fprintf('ScanImage DAQ task class is not on the MATLAB path.\n');
        return;
    end
    tasks=dabs.ni.daqmx.Task.getTaskMap();
    names=keys(tasks);
    for k=1:numel(names)
        task=tasks(names{k}); values=struct(); unavailable=struct();
        fprintf('\nExisting task: %s\n',names{k});
        for j=1:numel(fields)
            field=fields{j};
            try
                value=get(task,field); values.(field)=value;
                if isnumeric(value), shown=mat2str(value); else, shown=char(string(value)); end
                fprintf('  %s: %s\n',field,shown);
            catch err
                unavailable.(field)=err.message;
            end
        end
        report.Tasks(end+1)=struct('Name',names{k},'Settings',values,'Unavailable',unavailable);
    end
    if isempty(names)
        fprintf('No registered tasks. Task settings are unavailable until tasks exist.\n');
    end
    fprintf('\nThese are configuration readbacks, not measured output lag, settling or optical extinction.\n');
end
