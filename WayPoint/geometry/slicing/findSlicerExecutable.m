function exe = findSlicerExecutable()

    % ------------------------------------------------------------
    % Locate WayPoint relative to this function
    % ------------------------------------------------------------
    slicingDir = fileparts(mfilename('fullpath'));
    geometryDir = fileparts(slicingDir);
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

    error('WPSlicer:NotBuilt', ...
        'Slicer executable not found. Build the C++ slicer first.');
end