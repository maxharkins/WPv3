function paths = wpTileMeshRasterSegments(segs, centers, fovSize, layout, exposurePolicy, overlapWidth)
% Clip mask-local horizontal raster segments into tile-local galvo paths.
% segs = [xLeft y xRight y]; centers are mask-local, NOT stage/world XY.
% Every tile scans its full FOV, including redundant exposure where adjacent
% FOVs overlap. Hamiltonian ordering runs only
% on the clipped strokes within this tile/layer, as in the original builder.
% Ordered endpoint pairs form one continuous path; no per-stroke breaks.
% Adaptive mode accepts arbitrary centers and assigns shared raster intervals
% to the earliest field in route order. Legacy grid overlap is unchanged.
    if nargin<4, layout='grid'; end
    % Preserve the legacy three-argument API. The adaptive builder supplies
    % its explicit policy for either layout.
    if nargin<5
        if strcmp(layout,'adaptive'), exposurePolicy='once'; else, exposurePolicy='all'; end
    end
    if nargin<6, overlapWidth=0; end
    if ~any(strcmp(exposurePolicy,{'once','configured','all'}))
        error('WPScan:MeshExposurePolicy','Unknown mesh overlap exposure policy.');
    end
    validateattributes(overlapWidth,{'numeric'},{'real','finite','scalar','nonnegative'});
    if strcmp(exposurePolicy,'configured') && overlapWidth==0, exposurePolicy='once'; end
    if ~any(strcmp(layout,{'grid','adaptive'}))
        error('WPScan:MeshTileLayout','Unknown tile layout.');
    end
    if isscalar(fovSize), fovSize = [fovSize fovSize]; end
    validateattributes(fovSize, {'numeric'}, {'vector','numel',2,'positive','finite'});
    fovSize = reshape(fovSize,1,2);
    if isempty(centers) || size(centers,2) ~= 2 || any(~isfinite(centers(:)))
        error('WPScan:MeshTileCenters','STL raster tiling requires finite mask-local XY tile centers.');
    end
    xs = unique(centers(:,1)); ys = unique(centers(:,2));
    if size(unique(centers,'rows'),1)~=size(centers,1)
        error('WPScan:MeshTileCenters','Duplicate stage centers are not allowed.');
    end
    if strcmp(layout,'grid') && (size(unique(centers,'rows'),1) ~= numel(xs)*numel(ys) || size(centers,1) ~= numel(xs)*numel(ys))
        error('WPScan:MeshTileGrid','STL raster tiling requires a complete rectangular grid of unique tile centers.');
    end
    if strcmp(layout,'grid') && (any(diff(xs) > fovSize(1)+1e-9) || any(diff(ys) > fovSize(2)+1e-9))
        error('WPScan:MeshTileGaps','STL stage tile spacing exceeds the XY field of view; coverage would have gaps.');
    end
    if ~isempty(segs) && (size(segs,2) ~= 4 || any(~isfinite(segs(:))) || ...
            any(abs(segs(:,2)-segs(:,4)) > 1e-9) || any(segs(:,3)<segs(:,1)))
        error('WPScan:MeshRasterSegments','STL raster tiling expects finite horizontal [xLeft y xRight y] segments.');
    end
    paths = cell(size(centers,1),1);
    if strcmp(exposurePolicy,'configured')
        windows=wpMeshExposureWindows(centers,fovSize,overlapWidth);
    end
    for t = 1:size(centers,1)
        c = centers(t,:);
        lo = c-fovSize/2; hi = c+fovSize/2;
        if isempty(segs), paths{t}=zeros(0,2); continue; end
        % Include all geometry in this FOV, even if another tile scans it too.
        keep = segs(:,2)>=lo(2) & segs(:,2)<=hi(2);
        clipped = segs(keep,:);
        clipped(:,1)=max(clipped(:,1),lo(1));
        clipped(:,3)=min(clipped(:,3),hi(1));
        clipped=clipped(clipped(:,3)-clipped(:,1)>1e-9,:);
        if strcmp(exposurePolicy,'configured')
            % A window union may overlap itself after expansion. Merge its
            % scanline intervals before clipping to avoid intra-field repeats.
            pieces=windows{t}; output=zeros(0,4);
            for row=1:size(clipped,1)
                y=clipped(row,2);
                bands=pieces(pieces(:,2)<=y & pieces(:,4)>=y,[1 3]);
                if isempty(bands), continue; end
                bands=sortrows(bands,1); merged=bands(1,:);
                for k=2:size(bands,1)
                    if bands(k,1)<=merged(end,2)+1e-9
                        merged(end,2)=max(merged(end,2),bands(k,2));
                    else
                        merged(end+1,:)=bands(k,:); %#ok<AGROW>
                    end
                end
                for k=1:size(merged,1)
                    a=max(clipped(row,1),merged(k,1)); b=min(clipped(row,3),merged(k,2));
                    if b-a>1e-9, output(end+1,:)=[a y b y]; end %#ok<AGROW>
                end
            end
            clipped=output;
        elseif strcmp(exposurePolicy,'once')
            % Subtract earlier fields from each horizontal exposure stroke.
            % This works for arbitrary overlaps, unlike grid midpoint bounds.
            for previous=1:t-1
                a=centers(previous,:)-fovSize/2;
                b=centers(previous,:)+fovSize/2;
                shared=clipped(:,2)>=a(2) & clipped(:,2)<=b(2) & ...
                    clipped(:,1)<b(1) & clipped(:,3)>a(1);
                rows=clipped(shared,:); clipped=clipped(~shared,:);
                left=rows; left(:,3)=min(left(:,3),a(1));
                right=rows; right(:,1)=max(right(:,1),b(1));
                clipped=[clipped;left(left(:,3)-left(:,1)>1e-9,:); ...
                    right(right(:,3)-right(:,1)>1e-9,:)]; %#ok<AGROW>
                if isempty(clipped), break; end
            end
        end
        if isempty(clipped), paths{t}=zeros(0,2); continue; end
        mids=[(clipped(:,1)+clipped(:,3))/2,clipped(:,2)];
        ordered=getHamiltonianPath(mids);
        [~,order]=ismember(ordered,mids,'rows');
        clipped=clipped(order,:);
        p=zeros(2*size(clipped,1),2);
        last=[];
        for s=1:size(clipped,1)
            ends=[clipped(s,1:2);clipped(s,3:4)]-c;
            if ~isempty(last) && norm(last-ends(2,:))<norm(last-ends(1,:))
                ends=flipud(ends);
            end
            p(2*s-1:2*s,:)=ends;
            last=ends(2,:);
        end
        paths{t}=p;
    end
end
