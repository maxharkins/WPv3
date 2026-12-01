function [centers,info]=wpPlanMeshStageCoverage(segments,fov,overlap,startXY)
% Geometric set cover of the ACTUAL STL raster strokes, without polyshape.
% segments: [xLeft y xRight y], mask-local microns, across every Z slice.
% Interval subtraction checks full strokes, never just sampled endpoints.
    if isscalar(fov), fov=[fov fov]; end
    validateattributes(fov,{'numeric'},{'real','finite','positive','numel',2});
    validateattributes(overlap,{'numeric'},{'real','finite','nonnegative','scalar'});
    fov=reshape(fov,1,2); usable=fov-overlap;
    if any(usable<=0), error('WPScan:TileOverlap','Overlap must be smaller than both FOV dimensions.'); end
    if size(segments,2)~=4 || any(~isfinite(segments(:))) || ...
            any(segments(:,1)>segments(:,3)) || any(segments(:,2)~=segments(:,4))
        error('WPScan:MeshRasterSegments','Expected finite horizontal [xLeft y xRight y] strokes.');
    end
    segments=unique(segments(segments(:,3)>segments(:,1),:),'rows');
    centers=zeros(0,2);
    info=struct('candidateCount',0,'tileCount',0,'baselineTileCount',0, ...
        'uncoveredLength_um',0,'routeLength_um',0,'initialRouteLength_um',0, ...
        'uniqueStrokeCount',size(segments,1));
    if isempty(segments), return; end
    lo=[min(segments(:,1)) min(segments(:,2))];
    hi=[max(segments(:,3)) max(segments(:,2))];
    if nargin<4 || isempty(startXY), startXY=lo; end
    validateattributes(startXY,{'numeric'},{'real','finite','numel',2});
    startXY=reshape(startXY,1,2);
    % Match the tile clipper's numerical zero-length threshold. Tolerance is
    % per interval, not proportional to the aggregate length of many slices.
    tol=1e-9;
    coarse=gridCenters(lo,hi,usable,1);
    counts=max(1,ceil(max(0,hi-lo-usable)./(usable/2))+1);
    if prod(counts)<=6000, fine=gridCenters(lo,hi,usable,2); else, fine=coarse; end
    candidates=unique([coarse;fine;(lo+hi)/2],'rows','stable');
    boxes=[candidates-usable/2 candidates+usable/2];
    upper=zeros(size(boxes,1),1);
    for k=1:size(boxes,1), upper(k)=coveredLength(segments,boxes(k,:)); end
    active=upper>0; candidates=candidates(active,:); boxes=boxes(active,:); upper=upper(active);
    info.candidateCount=size(boxes,1);
    remaining=segments; chosen=zeros(0,1);
    while ~isempty(remaining)
        [score,k]=max(upper);
        if isempty(score) || score<=0
            error('WPScan:CoverageGap','Candidate fields leave an uncovered raster interval.');
        end
        actual=coveredLength(remaining,boxes(k,:)); upper(k)=actual;
        others=upper; others(k)=-inf;
        if actual<max(others), continue; end
        if actual<=0, upper(k)=0; continue; end
        chosen(end+1,1)=k; %#ok<AGROW>
        remaining=outsideField(remaining,boxes(k,:),tol); upper(k)=0;
    end
    chosen=prune(chosen,boxes,segments,tol);
    [~,coarseIds]=ismember(coarse,candidates,'rows'); coarseIds=coarseIds(coarseIds>0);
    coarseIds=prune(coarseIds,boxes,segments,tol);
    info.baselineTileCount=numel(coarseIds);
    if numel(coarseIds)<numel(chosen), chosen=coarseIds; end
    remaining=segments;
    for k=chosen(:).', remaining=outsideField(remaining,boxes(k,:),tol); end
    if ~isempty(remaining)
        error('WPScan:CoverageGap','Selected fields leave %d uncovered raster intervals.',size(remaining,1));
    end
    centers=candidates(chosen,:);
    [centers,initialLength]=wpOrderStageRoute(centers,startXY);
    info.tileCount=size(centers,1);
    info.routeLength_um=sum(vecnorm(diff([startXY;centers]),2,2));
    info.initialRouteLength_um=initialLength;
end

function score=coveredLength(segs,box)
    rows=segs(:,2)>=box(2) & segs(:,2)<=box(4);
    score=sum(max(0,min(segs(rows,3),box(3))-max(segs(rows,1),box(1))));
end

function result=outsideField(segs,box,tol)
    hit=segs(:,2)>=box(2) & segs(:,2)<=box(4) & segs(:,1)<box(3) & segs(:,3)>box(1);
    rows=segs(hit,:);
    left=rows; left(:,3)=min(left(:,3),box(1));
    right=rows; right(:,1)=max(right(:,1),box(3));
    result=[segs(~hit,:);left(left(:,3)-left(:,1)>tol,:);right(right(:,3)-right(:,1)>tol,:)];
end

function ids=prune(ids,boxes,segs,tol)
    for j=numel(ids):-1:1
        remaining=segs;
        for k=[1:j-1 j+1:numel(ids)]
            remaining=outsideField(remaining,boxes(ids(k),:),tol);
            if isempty(remaining), break; end
        end
        if isempty(remaining), ids(j)=[]; end
    end
end

function c=gridCenters(lo,hi,sizeXY,subdivisions)
    axesXY=cell(1,2);
    for d=1:2
        if hi(d)-lo(d)<=sizeXY(d)
            axesXY{d}=mean([lo(d) hi(d)]);
        else
            a=lo(d)+sizeXY(d)/2; b=hi(d)-sizeXY(d)/2;
            n=ceil((b-a)/(sizeXY(d)/subdivisions));
            axesXY{d}=linspace(a,b,n+1);
        end
    end
    [x,y]=meshgrid(axesXY{1},axesXY{2}); c=[x(:) y(:)];
end
