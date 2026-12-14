function [key,center,source]=wpMeshDiskCacheKey(vertices,faces,spacing,zstep,fov,overlap)
% Geometry cache is invariant to vertex numbering, face winding and translation.
% Coarse hashing is only an index; exact normalized geometry is verified too.
    root=fileparts(fileparts(mfilename('fullpath')));
    center=(min(vertices,[],1)+max(vertices,[],1))/2;
    normalized=vertices-center;
    quantized=int64(floor(normalized*1e4+.2718281828459045));
    [canonical,~,indices]=unique(quantized,'rows');
    triangles=int32(sortrows(sort(reshape(indices(faces(:)),size(faces)),2)));
    [precise,~,preciseIndices]=unique(normalized,'rows');
    preciseFaces=int32(sortrows(sort(reshape(preciseIndices(faces(:)),size(faces)),2)));
    parameters=double([spacing zstep fov overlap]);
    source=struct('Vertices',precise,'Faces',preciseFaces,'Parameters',parameters);
    engine=System.Security.Cryptography.SHA256.Create();guard=onCleanup(@()engine.Dispose()); %#ok<NASGU>
    version=unicode2native(fileread(fullfile(root,'tools','python-slicer','slice_mesh.py')),'UTF-8');
    bytes=[typecast(int64([size(canonical) size(triangles)]),'uint8').'; ...
        typecast(canonical(:),'uint8');typecast(triangles(:),'uint8'); ...
        typecast(round(parameters,9),'uint8').';version(:)];
    key=lower(reshape(dec2hex(uint8(engine.ComputeHash(bytes)),2).',1,[]));
end
