function stlPath = cacheMeshSTL(object)

    mesh = triangulation(object.Faces, object.Points);

    stlPath = [tempname(tempdir), '.stl'];
    stlwrite(mesh, stlPath, 'binary');

end