function app=wpStartController(scanPort,stagePort)
% Connect WayPoint to persistent SIMULATED controllers without ScanImage.
% Start StageController and ScanController --serve before calling this.
    arguments
        scanPort (1,1) double {mustBeInteger,mustBeInRange(scanPort,1,65535)} = 48322
        stagePort (1,1) double {mustBeInteger,mustBeInRange(stagePort,1,65535)} = 48321
    end
    config=struct('Persistent',true,'ScanPort',scanPort,'StagePort',stagePort);
    setappdata(groot,'WPSimulationStartup',config);
    cleanup=onCleanup(@()rmappdata(groot,'WPSimulationStartup')); %#ok<NASGU>
    app=WP();
end
