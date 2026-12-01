function index=wpPatchCaptureTiffMetadata(file,metadata,pageMetadataFcn)
% Preserve native TIFF descriptions and add measured per-page metadata.
    t=Tiff(file,'r+');guard=onCleanup(@()t.close());index=zeros(0,4);
    count=numel(imfinfo(file));marker='CustomMetadataJSON:';
    for directory=1:count
        t.setDirectory(directory);description='';
        try description=t.getTag('ImageDescription');catch,end
        page=metadata;
        if ~isempty(pageMetadataFcn)
            position=pageMetadataFcn(description);keys=fieldnames(position);
            for k=1:numel(keys),page.(keys{k})=position.(keys{k});end
            index(end+1,:)=[position.tile_index position.z_index position.frame_number directory]; %#ok<AGROW>
        end
        at=strfind(description,marker);
        if ~isempty(at),description=description(1:at(1)-1);end
        description=sprintf('%s\n%s%s',strtrim(description),marker,jsonencode(page));
        t.setTag('ImageDescription',description);t.rewriteDirectory();
    end
end
