function app=wpStartHardware(manifestFile,scanPort,stagePort)
% Connect to existing hardware services. This function never launches devices.
    arguments
        manifestFile (1,:) char
        scanPort (1,1) double {mustBeInteger,mustBeInRange(scanPort,1,65535)} = 48322
        stagePort (1,1) double {mustBeInteger,mustBeInRange(stagePort,1,65535)} = 48323
    end
    hardware=jsondecode(fileread(manifestFile));
    assert(hardware.v==1 && hardware.hardwareStartAllowed,'WPScan:Commissioning', ...
        'A commissioned hardware export manifest is required.');
    validateattributes(hardware.stageScale,{'numeric'},{'numel',3,'real','finite','nonzero'});
    validateattributes(hardware.stageOffset,{'numeric'},{'numel',3,'real','finite'});
    config=struct('Persistent',true,'ScanPort',scanPort,'StagePort',stagePort,'Hardware',hardware);
    setappdata(groot,'WPSimulationStartup',config);
    cleanup=onCleanup(@()rmappdata(groot,'WPSimulationStartup')); %#ok<NASGU>
    app=WP();
end
