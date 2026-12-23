function app=wpStartSimulated(buildDir,stagePort,clockHz)
% Launch WayPoint with a simulated ScanController and loopback stage.
    arguments
        buildDir (1,1) string
        stagePort (1,1) double {mustBeInteger,mustBeInRange(stagePort,1,65535)} = 48321
        clockHz (1,1) double {mustBeInteger,mustBeInRange(clockHz,1,100000)} = 1000
    end
    executable=fullfile(buildDir,'ScanController');
    if ispc, executable=[executable '.exe']; end
    if ~isfile(executable)
        error('WPScan:SimulatorBuild','ScanController was not found at %s.',executable);
    end
    config=struct('Executable',char(executable),'StagePort',stagePort,'ClockHz',clockHz);
    setappdata(groot,'WPSimulationStartup',config);
    cleanup=onCleanup(@()rmappdata(groot,'WPSimulationStartup')); %#ok<NASGU>
    app=WP();
end
