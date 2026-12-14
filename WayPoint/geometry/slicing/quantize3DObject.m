function [quantization, cleanup] = quantize3DObject(object)
%QUANTIZE3DOBJECT Sample mesh occupancy and encode it as merged rectangles.

    % Validate mesh geometry
    if ~object.is3DBase || isempty(object.Faces)
        error('WPQuantizer:Geometry', ...
            'This quantizer requires a 3D triangle mesh.');
    end

    % Create an isolated temporary folder
    jobDir = tempname(tempdir);
    [ok, message] = mkdir(jobDir);
    if ~ok
        error('WPQuantizer:TempDir', '%s', message);
    end

    cleanup = onCleanup(@() removeJobFolder(jobDir));

    % Generate merged rectangles
    stlPath = cacheMeshSTL(object, jobDir);
    outPath = fullfile(jobDir, 'rectangles.wpr');

    settings = object.ScanSettings;
    quantizeSTLVolume(stlPath, outPath, ...
        settings.slice_xy_resolution_um, ...
        settings.slice_z_resolution_um);

    quantization = struct( ...
        'FilePath', outPath, ...
        'Header', readQuantizedRectangles(outPath));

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