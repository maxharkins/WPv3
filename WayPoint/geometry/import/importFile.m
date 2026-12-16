function importFile(hWP, filePath)
% allowed:
    % txt (scanpaths, pointcloud)
    % STL
    % svg/png/other 2D images

    % Updated FEB. 11, 2026, 10:52
    % ------------------------------------------------------------
    % Select file
    % ------------------------------------------------------------
    if nargin == 2 && ~isempty(filePath)

    else
        % then browse:
        browseStartDir = resolveDefaultImportDir();

        [file, path] = uigetfile(fullfile(browseStartDir, '*.*'), 'Select import file');
        if isequal(file, 0)
            filePath = [];
        else
            filePath = fullfile(path, file);
        end
    end
    
    if isempty(filePath)
        return;
    end

    % ------------------------------------------------------------
    % Load geometry before changing the scene
    % ------------------------------------------------------------
    objects = readImportObjects(filePath);
    if isempty(objects)
        return;
    end

    % ------------------------------------------------------------
    % Add imported objects to the scene
    % ------------------------------------------------------------
    if isempty(hWP.hScene)
        hWP.hScene = WPScene();
    end
    indices = hWP.hScene.addObjects(objects);
    refreshObjectList(hWP, indices(end));
    refreshPlot(hWP);
end

function startDir = resolveDefaultImportDir()
% Prefer known Zhang&Brown import roots inside Box.
    zhangBrownDir = wpFindZhangBrownFolder('StartDir', pwd);
    if ~isempty(zhangBrownDir)
        candidates = {
            fullfile(zhangBrownDir, 'Scan Objects')
            fullfile(zhangBrownDir, 'ScanObjects')
            zhangBrownDir
        };
        for i = 1:numel(candidates)
            if isfolder(candidates{i})
                startDir = candidates{i};
                return;
            end
        end
    end

    startDir = pwd;
end
