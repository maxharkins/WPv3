function exe = findQuantizerExecutable()

    % ------------------------------------------------------------
    % Locate WayPoint relative to this function
    % ------------------------------------------------------------
    geometryBackendDir = fileparts(mfilename('fullpath'));
    geometryDir = fileparts(geometryBackendDir);
    wayPointDir = fileparts(geometryDir);

    buildDir = fullfile(wayPointDir, 'native', 'slicer', 'build');

    % ------------------------------------------------------------
    % Find the compiled executable
    % ------------------------------------------------------------
    if ispc
        candidates = {
            fullfile(buildDir, 'Release', 'wpslicer.exe')
            fullfile(buildDir, 'wpslicer.exe')
        };
    else
        candidates = {fullfile(buildDir, 'wpslicer')};
    end

    for i = 1:numel(candidates)
        if isfile(candidates{i})
            exe = candidates{i};
            return;
        end
    end

    error('WPQuantizer:NotBuilt', ...
        'Quantizer executable not found. Build the native backend first.');
end