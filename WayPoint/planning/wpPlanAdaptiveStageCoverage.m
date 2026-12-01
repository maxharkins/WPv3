function [centers, info] = wpPlanAdaptiveStageCoverage(region, fov, overlap, startXY)
% Hardware-free geometric set cover for ABLATION ONLY, in mask-local um.
% Candidate rectangles use FOV-overlap as their conservative usable size.
% Greedy marginal-area selection, redundancy removal, and open-route 2-opt.
% Exact polygon differences verify coverage to numerical area tolerance.
% No Optimization Toolbox, motor queries, app state, or imaging dependencies.
    if isscalar(fov), fov=[fov fov]; end
    validateattributes(fov,{'numeric'},{'real','finite','positive','numel',2});
    validateattributes(overlap,{'numeric'},{'real','finite','nonnegative','scalar'});
    fov=reshape(fov,1,2); usable=fov-overlap;
    if any(usable<=0), error('WPScan:TileOverlap','Overlap must be smaller than both FOV dimensions.'); end
    if ~isa(region,'polyshape'), error('WPScan:CoverageRegion','Expected a polyshape region.'); end
    centers=zeros(0,2);
    info=struct('candidateCount',0,'tileCount',0,'baselineTileCount',0, ...
        'uncoveredArea_um2',0,'routeLength_um',0,'initialRouteLength_um',0);
    if isempty(region.Vertices), return; end
    [xl,yl]=boundingbox(region); lo=[xl(1) yl(1)]; hi=[xl(2) yl(2)];
    if nargin<4 || isempty(startXY), startXY=lo; end
    validateattributes(startXY,{'numeric'},{'real','finite','numel',2});
    startXY=reshape(startXY,1,2);
    tol=max(1e-10,area(region)*1e-12);
    % Coarse coverage is also a fallback: never select more stops than this.
    coarse=gridCenters(lo,hi,usable,1);
    fine=gridCenters(lo,hi,usable,2);
    % Bound candidate work for very large jobs; coarse still guarantees cover.
    if size(fine,1)>6000, fine=coarse; end
    pieces=regions(region); extra=zeros(numel(pieces),2);
    for k=1:numel(pieces)
        [x,y]=boundingbox(pieces(k)); extra(k,:)=[mean(x) mean(y)];
    end
    candidates=unique([coarse;fine;extra],'rows','stable');
    boxes=cell(size(candidates,1),1); upper=zeros(size(candidates,1),1);
    for k=1:numel(boxes)
        boxes{k}=fieldBox(candidates(k,:),usable);
        upper(k)=area(intersect(region,boxes{k}));
    end
    active=upper>tol; candidates=candidates(active,:); boxes=boxes(active); upper=upper(active);
    info.candidateCount=numel(boxes);
    remaining=region; chosen=zeros(0,1);
    % Lazy greedy: stale marginal areas are upper bounds as remaining shrinks.
    while area(remaining)>tol
        [score,k]=max(upper);
        if isempty(score) || score<=tol
            error('WPScan:CoverageGap','Candidate fields cannot cover the remaining polygon.');
        end
        actual=area(intersect(remaining,boxes{k})); upper(k)=actual;
        others=upper; others(k)=-inf;
        if actual+tol<max(others), continue; end
        if actual<=tol, upper(k)=0; continue; end
        chosen(end+1,1)=k; %#ok<AGROW>
        remaining=subtract(remaining,boxes{k}); upper(k)=0;
    end
    % Drop any field fully covered by the others, checking actual geometry.
    chosen=prune(chosen,boxes,region,tol);
    [~,coarseIds]=ismember(coarse,candidates,'rows'); coarseIds=coarseIds(coarseIds>0);
    coarseIds=prune(coarseIds,boxes,region,tol);
    info.baselineTileCount=numel(coarseIds);
    if numel(coarseIds)<numel(chosen), chosen=coarseIds; end
    covered=polyshape();
    for k=chosen(:).', covered=union(covered,boxes{k}); end
    gap=area(subtract(region,covered));
    if gap>tol, error('WPScan:CoverageGap','Uncovered slice area: %.12g um^2.',gap); end
    centers=candidates(chosen,:);
    [centers,initialLength]=orderRoute(centers,startXY);
    info.tileCount=size(centers,1); info.uncoveredArea_um2=gap;
    info.routeLength_um=routeLength(centers,startXY);
    info.initialRouteLength_um=initialLength;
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

function p=fieldBox(c,fov)
    a=c-fov/2; b=c+fov/2;
    p=polyshape([a(1) b(1) b(1) a(1)],[a(2) a(2) b(2) b(2)]);
end

function ids=prune(ids,boxes,region,tol)
    for j=numel(ids):-1:1
        remaining=region;
        for k=[1:j-1 j+1:numel(ids)]
            remaining=subtract(remaining,boxes{ids(k)});
            if area(remaining)<=tol, break; end
        end
        if area(remaining)<=tol, ids(j)=[]; end
    end
end

function [p,initialLength]=orderRoute(p,startXY)
    % Open path: do not charge a fictitious return to the starting position.
    n=size(p,1); pool=p; p=zeros(n,2); prev=startXY;
    for i=1:n
        [~,k]=min(sum((pool-prev).^2,2));
        p(i,:)=pool(k,:); prev=p(i,:); pool(k,:)=[];
    end
    initialLength=routeLength(p,startXY);
    for pass=1:5
        changed=false;
        for i=1:n-1
            if i==1, a=startXY; else, a=p(i-1,:); end
            for j=i+1:n
                old=norm(a-p(i,:)); new=norm(a-p(j,:));
                if j<n
                    old=old+norm(p(j,:)-p(j+1,:));
                    new=new+norm(p(i,:)-p(j+1,:));
                end
                if new<old-1e-9
                    p(i:j,:)=flipud(p(i:j,:)); changed=true;
                end
            end
        end
        if ~changed, break; end
    end
end

function d=routeLength(p,startXY)
    d=sum(vecnorm(diff([startXY;p]),2,2));
end
