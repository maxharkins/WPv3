function paths = wpTileMeshRasterSegments(segs, centers, fovSize)
% Clip mask-local horizontal raster segments into tile-local galvo paths.
% segs = [xLeft y xRight y]; centers are mask-local, NOT stage/world XY.
% Every tile scans its full FOV, including redundant exposure where adjacent
% FOVs overlap. Hamiltonian ordering runs only
% on the clipped strokes within this tile/layer, as in the original builder.
% Ordered endpoint pairs form one continuous path; no per-stroke breaks.
    if isscalar(fovSize), fovSize = [fovSize fovSize]; end
    validateattributes(fovSize, {'numeric'}, {'vector','numel',2,'positive','finite'});
    fovSize = reshape(fovSize,1,2);
    if isempty(centers) || size(centers,2) ~= 2 || any(~isfinite(centers(:)))
        error('WPScan:MeshTileCenters','STL raster tiling requires finite mask-local XY tile centers.');
    end
    xs = unique(centers(:,1)); ys = unique(centers(:,2));
    if size(unique(centers,'rows'),1) ~= numel(xs)*numel(ys) || size(centers,1) ~= numel(xs)*numel(ys)
        error('WPScan:MeshTileGrid','STL raster tiling requires a complete rectangular grid of unique tile centers.');
    end
    if any(diff(xs) > fovSize(1)+1e-9) || any(diff(ys) > fovSize(2)+1e-9)
        error('WPScan:MeshTileGaps','STL stage tile spacing exceeds the XY field of view; coverage would have gaps.');
    end
    if ~isempty(segs) && (size(segs,2) ~= 4 || any(~isfinite(segs(:))) || ...
            any(abs(segs(:,2)-segs(:,4)) > 1e-9) || any(segs(:,3)<segs(:,1)))
        error('WPScan:MeshRasterSegments','STL raster tiling expects finite horizontal [xLeft y xRight y] segments.');
    end
    paths = cell(size(centers,1),1);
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
