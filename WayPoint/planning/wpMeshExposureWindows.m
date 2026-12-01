function windows = wpMeshExposureWindows(centers, fov, overlapWidth)
% Partition conservative coverage cores into exclusive rectangles, then expand ownership by
% half the explicitly requested seam width. Incidental FOV overlap does not
% become a repeated exposure region. Coordinates: [xmin ymin xmax ymax].
    if isscalar(fov), fov=[fov fov]; end
    validateattributes(overlapWidth,{'numeric'},{'real','finite','scalar','positive'});
    if overlapWidth>=min(fov), error('WPScan:TileOverlap','Overlap must be smaller than FOV.'); end
    fields=[centers-fov/2 centers+fov/2]; coreSize=fov-overlapWidth;
    cores=[centers-coreSize/2 centers+coreSize/2]; windows=cell(size(centers,1),1);
    for t=1:size(centers,1)
        pieces=cores(t,:);
        for k=1:t-1
            next=zeros(0,4);
            for j=1:size(pieces,1)
                r=pieces(j,:); a=max(r(1:2),cores(k,1:2)); b=min(r(3:4),cores(k,3:4));
                if any(b<=a), next(end+1,:)=r; continue; end %#ok<AGROW>
                fragments=[r(1) r(2) a(1) r(4); b(1) r(2) r(3) r(4); ...
                    a(1) r(2) b(1) a(2); a(1) b(2) b(1) r(4)];
                keep=all(fragments(:,3:4)-fragments(:,1:2)>1e-9,2);
                next=[next;fragments(keep,:)]; %#ok<AGROW>
            end
            pieces=next;
            if isempty(pieces), break; end
        end
        pieces=pieces+[-1 -1 1 1]*(overlapWidth/2);
        pieces(:,1:2)=max(pieces(:,1:2),fields(t,1:2));
        pieces(:,3:4)=min(pieces(:,3:4),fields(t,3:4));
        windows{t}=pieces;
    end
end
