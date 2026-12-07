function process = wpEnsureStageService()
% Start the local XY service when absent. Never opens COM5 from MATLAB.
% Managed instances exit themselves after the client disconnects and stops finish.
    process = [];
    if listening(), return; end
    root = fileparts(fileparts(mfilename('fullpath')));
    serviceDir = fullfile(root,'stage-service');
    exe = fullfile(serviceDir,'build','proscan-service.exe');
    assert(isfile(exe),'WPStage:MissingService', ...
        'Stage service executable missing. Run stage-service/build.ps1 first.');
    logDir = fullfile(serviceDir,'logs');
    if ~isfolder(logDir), mkdir(logDir); end
    logFile = fullfile(logDir,['wp-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '.jsonl']);
    info = System.Diagnostics.ProcessStartInfo;
    info.FileName = exe;
    info.WorkingDirectory = serviceDir;
    info.UseShellExecute = false;
    info.CreateNoWindow = true;
    info.Arguments = sprintf('--enable-motion --tcp-port 49305 --baud 9600 --poll-ms 200 --idle-exit-ms 5000 --log "%s"',logFile);
    process = System.Diagnostics.Process.Start(info);
    started = tic;
    while ~listening()
        if process.HasExited
            % A concurrently launched service may have won the exclusive bind.
            if listening(), return; end
            error('WPStage:ServiceExited','Stage service exited during startup (code %d). Log: %s',process.ExitCode,logFile);
        end
        if toc(started)>3
            error('WPStage:ServiceTimeout','Stage service did not listen within 3 seconds. Log: %s',logFile);
        end
        pause(0.05);
    end
end

function tf = listening()
% Inspect listeners without opening a temporary controlling connection.
    properties = System.Net.NetworkInformation.IPGlobalProperties.GetIPGlobalProperties();
    endpoints = properties.GetActiveTcpListeners();
    tf = false;
    for k=1:endpoints.Length
        endpoint = endpoints(k);
        if endpoint.Port==49305 && strcmp(char(endpoint.Address.ToString()),'127.0.0.1')
            tf=true; return;
        end
    end
end
