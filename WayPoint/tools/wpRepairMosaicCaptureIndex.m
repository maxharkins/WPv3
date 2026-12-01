function manifest=wpRepairMosaicCaptureIndex(file)
% Reindex an already completed GRAB from its native headers and measured trace.
    value=load(file,'manifest');manifest=value.manifest;
    assert(strcmp(manifest.status,'completed'),'Only completed mosaics can be repaired');
    positions=manifest.nativeRuns{1}.positions;capture=manifest.captures{1};
    % Old mapping placed all six pages at tile 1. Infer saved frames per slice
    % from total directories, with one saved channel in this authorized test.
    pages=0;for k=1:numel(capture.files),pages=pages+numel(imfinfo(capture.files{k}));end
    fps=pages/numel(positions);assert(fps==fix(fps)&&fps>=1);
    index=zeros(0,5);
    for k=1:numel(capture.files)
        part=wpPatchCaptureTiffMetadata(capture.files{k},capture.metadata, ...
            @(description)wpMosaicFrameMetadata(description,positions,fps,size(positions,2)));
        index=[index;part repmat(k,size(part,1),1)]; %#ok<AGROW>
    end
    for tile=1:size(positions,1)
        out=capture;out.metadata=positions{tile,1};out.planeMetadata=positions(tile,:);
        out.pageIndex=index(index(:,1)==tile,:);assert(~isempty(out.pageIndex));
        manifest.captures{tile}=out;
    end
    manifest.indexRepaired=datetime('now');save(file,'manifest');
end
