function [slices, cleanup] = slice3DObject(object)

    % Validate mesh geometry
    if ~object.is3DBase || isempty(object.Faces)
        error('WPSlicer:Geometry', ...
            'This slicer requires a 3D triangle mesh.');
    end

    % Create an isolated temporary folder
    jobDir = tempname(tempdir);
    [ok, message] = mkdir(jobDir);
    if ~ok
        error('WPSlicer:TempDir', '%s', message);
    end

    cleanup = onCleanup(@() removeJobFolder(jobDir));

    % Generate merged rectangles
    stlPath = cacheMeshSTL(object, jobDir);
    outPath = fullfile(jobDir, 'rectangles.wpr');

    settings = object.ScanSettings;
    sliceSTLVolume(stlPath, outPath, ...
        settings.slice_xy_resolution_um, ...
        settings.slice_z_resolution_um);

    slices = struct( ...
        'FilePath', outPath, ...
        'Header', readSliceRectangles(outPath));

    delete(stlPath);
end

function removeJobFolder(jobDir)

    % ------------------------------------------------------------
    % Remove this job's temporary files
    % ------------------------------------------------------------
    if isfolder(jobDir)
        rmdir(jobDir, 's');
    end

end