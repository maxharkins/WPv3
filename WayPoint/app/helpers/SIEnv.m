function SIEnv(workspaceName)
%SETSCANIMAGE Configure MATLAB paths for ScanImage + WPv3 development.
%
% This is an environment bootstrap function that switches MATLAB between:
%   1) The stock ScanImage install ("original")
%   2) The local WPv3 development environment ("harkins")
%
% Place and maintain this function in WPv3 (control layer), not inside the
% ScanImage installation, so environment policy is version-controlled with
% the project.
%
% Usage:
%   setScanimage()               % Defaults to "original"
%   setScanimage("original")
%   setScanimage("harkins")      % Starts ScanImage with the RapidZ MDF and MaxHarkins settings

if nargin < 1
    workspaceName = "original";
end
workspaceName = lower(string(workspaceName));
assert(isscalar(workspaceName) && any(workspaceName == ["original", "harkins"]), ...
    'setScanimage:InvalidWorkspace', 'Use "original" or "harkins".');

% Check the currently loaded environment BEFORE changing any paths. Path
% changes can trigger ScanImage's clearAllDetector while resources still
% exist, causing their destructors to access an already-unloaded MDF.
if ~isempty(which('dabs.resources.ResourceStore')) && ...
        dabs.resources.ResourceStore.isInstantiated()
    error('setScanimage:ExistingResources', ...
        ['ScanImage resources still exist in this MATLAB session. ' ...
         'Close ScanImage and restart MATLAB before switching environments.']);
end

% Canonical roots for each environment.
scanImageRoot = "C:\Program Files\Vidrio\SI-Premium_2023.0.0_(2023-08-31)_30d238cd06";
maxDocsRoot   = "C:\Users\SCIENTIFICA\Documents\MaxHarkins";
labBoxRoot    = "C:\Users\SCIENTIFICA\Box\Zhang&Brown";
wpv3Root      = "C:\Users\SCIENTIFICA\Documents\MaxHarkins\WPv3";
sandboxRoot   = fullfile(char(maxDocsRoot), 'ScanImage (Sandbox)');

% Suppress expected warnings when removing paths that are not currently set.
warning('off', 'MATLAB:rmpath:DirNotFound');
cleanupObj = onCleanup(@() warning('on', 'MATLAB:rmpath:DirNotFound')); %#ok<NASGU>

rmpath(genpath(sandboxRoot));

switch workspaceName
    case "original"
        % Use the installed ScanImage as the active MATLAB cwd/context.
        cd(scanImageRoot);

        % Remove local development roots so stock behavior is not shadowed.
        rmpath(genpath(maxDocsRoot));
        rmpath(genpath(labBoxRoot));

    case "harkins"
        % Use the WPv3 repo as the active cwd/context.
        cd(wpv3Root);

        % Add local code + shared lab utilities into the MATLAB path.
        addpath(genpath(maxDocsRoot));
        addpath(genpath(labBoxRoot));

        % Remove ScanImage install tree from path to avoid function conflicts.
        rmpath(genpath(scanImageRoot));
        addpath(sandboxRoot, '-begin');

        mdfDir = fullfile(sandboxRoot, 'WayPoint MDFs');
        cfgFile = fullfile(mdfDir, 'MaxHarkins.cfg');
        assert(isfile(cfgFile), 'setScanimage:MissingConfig', ...
            'ScanImage configuration file not found: %s', cfgFile);

        % Ensure today's experiment folder tree exists for logging/export.
        try
            ctx = wpEnsureDailyExperimentFolder('Create', true);
            fprintf('[SIEnv] Daily experiment folder ready: %s\n', ctx.dayDir);
        catch ME
            warning('[SIEnv] Could not prepare daily experiment folder: %s', ME.message);
        end

        [hSI, hSICtl] = scanimage(fullfile(mdfDir, 'MP2000_2023_RapidZ.m'), ...
            fullfile(mdfDir, 'MaxHarkins.usr'));
        assert(~isempty(hSI) && ~isempty(hSICtl), 'setScanimage:StartupFailed', ...
            'ScanImage startup failed. See the preceding ScanImage error for details.');
        configSaver = hSI.hConfigurationSaver;
        if ~strcmpi(configSaver.cfgFilename, cfgFile)
            configSaver.cfgLoadConfig(cfgFile);
        end

    otherwise
        error('setScanimage:InvalidWorkspace', ...
            'Unknown workspace "%s". Use "original" or "harkins".', workspaceName);
end

end
