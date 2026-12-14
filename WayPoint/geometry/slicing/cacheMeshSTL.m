function stlPath = cacheMeshSTL(object, jobDir)

    % Use the supplied job folder, otherwise the system temp folder
    if nargin < 2 || isempty(jobDir)
        jobDir = tempdir;
    end

    % Save mesh geometry
    mesh = triangulation(object.Faces, object.Points);

    stlPath = [tempname(jobDir), '.stl'];
    stlwrite(mesh, stlPath, 'binary');

end