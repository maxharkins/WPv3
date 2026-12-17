function initializeApp(hWP)
    % Include calibration subfolders for existing nonrecursive MATLAB paths.
    calibrationRoot = fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))), 'calibration');
    addpath(fullfile(calibrationRoot, 'objectives'), fullfile(calibrationRoot, 'pockels'), fullfile(calibrationRoot, 'stage'));

    % setup with ScanImage handles
    hWP.hSI    = evalin('base', 'hSI');
    hWP.hSICtl = evalin('base', 'hSICtl');

    hWP.Config = getConfig();
    profile = wpObjectiveProfile();
    hWP.Config.ObjectiveId = profile.Id;
    hWP.Config.Imaging = struct('Zoom',1.3);
    hWP.Config.Scanning = struct('Zoom',1.3,'StartZStack','Deep', ...
        'BlankBeamInLargeJumps',false,'JumpThreshold_um',5,'OpenLoopMotion',false);
    hWP.SettingsPushTool.ClickedCallback = @(~,~) wpOpenSettings(hWP);
    hWP.SettingsPushTool.Tooltip = 'Objective, zoom and scanning settings';
    hWP.PowerCalibrationPushTool.ClickedCallback = @(~,~) handleCalibratePockelCellButton(hWP);
    hWP.PowerCalibrationPushTool.Tooltip = 'Load or measure Pockels cell power calibration';

    setupSceneCleanup(hWP);

    setupObjectControls(hWP);

    initializePlotXY(hWP)
    initializePlotZ(hWP)

    assignSettings(hWP)

    setupMosaicControls(hWP);

    setupVirtualStage(hWP)
end

function cfg = getConfig()
    cfg = [];

    cfg.WorkspaceDir = getWorkspaceDir();
    cfg.Stage=struct('Port',48231,'Token',getenv('WP_STAGE_TOKEN'));

    cfg.CacheDir = fullfile(cfg.WorkspaceDir, 'cache'); 
    if ~isfolder(cfg.CacheDir)
        mkdir(cfg.CacheDir);
    end

    function [wpPath] = getWorkspaceDir()
        fp = mfilename('fullpath');
        wpPath = fileparts(fp);
        while ~isempty(wpPath)
            [parentPath, folderName] = fileparts(wpPath);
            if strcmp(folderName, 'WayPoint')
                break
            end
            if strcmp(parentPath, wpPath)
                wpPath = '';
                break
            end
            wpPath = parentPath;
        end
    end
end


function initializePlotXY(obj)

end

function initializePlotZ(obj)

end

function assignSettings(obj)

end
