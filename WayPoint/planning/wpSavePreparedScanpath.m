function wpSavePreparedScanpath(file,queue,scene,defaults)
% Portable single MAT file; stream disk geometry one layer at a time.
    file=char(file);folder=fileparts(file);if isempty(folder),folder=pwd;end
    staging=[tempname(folder) '.mat'];
    guard=onCleanup(@()removeStaging(staging));
    scanpath=struct('Format','WayPoint prepared scanpath','Version',1, ...
        'Queue',queue,'Scene',scene,'Defaults',defaults);
    % Write a v7.3 container first so append never gathers all layers in RAM.
    save(staging,'scanpath','-v7.3');
    keys=containers.Map('KeyType','char','ValueType','char');
    for k=1:numel(queue.Objects)
        part=queue.Objects{k};
        if isfield(part,'PathCacheFolder'),part=rmfield(part,'PathCacheFolder');end
        for t=1:numel(part.Tiles)
            if ~isfield(part.Tiles,'LayerFiles'),continue;end
            for z=1:numel(part.Tiles(t).LayerFiles)
                source=char(part.Tiles(t).LayerFiles{z});
                if isKey(keys,source)
                    key=keys(source);
                else
                    key=sprintf('layer_%08d',keys.Count+1);
                    data=wpReadScanLayer(part.Tiles(t),z);
                    entry=struct();entry.(key)=data;
                    save(staging,'-struct','entry','-append');
                    keys(source)=key;
                end
                part.Tiles(t).LayerFiles{z}=key;
            end
        end
        scanpath.Queue.Objects{k}=part;
    end
    save(staging,'scanpath','-append');
    [ok,message]=movefile(staging,file,'f');
    assert(ok,'WPScan:Save','Could not save scanpath: %s',message);
end
function removeStaging(file)
    if isfile(file),delete(file);end
end
