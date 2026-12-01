function contours=wpStitchSliceSegments(segs,tolXY,closeTol,keepOpen)
% Stitch slice edges using a compact integer adjacency graph.
% One row sort builds the graph; each endpoint is visited at most once.
% Endpoint order matches the previous Map-based walk, without packed keys
% (which overflowed on large XY extents) or per-vertex array growth.
    n=size(segs,1); contours=cell(0,1);
    if n==0, return; end
    points=[segs(:,1:2);segs(:,3:4)];
    [~,~,node]=unique(round(points/tolXY),'rows');
    [~,order]=sortrows([node,(1:2*n).'],[1 2]);
    counts=accumarray(node,1);
    first=[1;1+cumsum(counts)]; cursor=first(1:end-1);
    edge=mod((1:2*n).'-1,n)+1;
    used=false(n,1); chain=zeros(2*n+1,1);
    contours=cell(n,1); count=0;
    for s=1:n
        if used(s), continue; end
        used(s)=true; left=n; right=n+1; chain(left)=s; chain(right)=s+n;
        for direction=[1 -1]
            if direction>0, current=node(chain(right)); else, current=node(chain(left)); end
            while true
                endpoint=0;
                while cursor(current)<first(current+1)
                    candidate=order(cursor(current)); cursor(current)=cursor(current)+1;
                    if ~used(edge(candidate)), endpoint=candidate; break; end
                end
                if endpoint==0, break; end
                used(edge(endpoint))=true;
                if endpoint<=n, other=endpoint+n; else, other=endpoint-n; end
                if direction>0
                    right=right+1; chain(right)=other;
                else
                    left=left-1; chain(left)=other;
                end
                current=node(other);
            end
        end
        poly=points(chain(left:right),:);
        if hypot(poly(1,1)-poly(end,1),poly(1,2)-poly(end,2))<=closeTol
            poly(end,:)=poly(1,:);
        elseif ~keepOpen
            continue;
        end
        count=count+1; contours{count}=poly;
    end
    contours=contours(1:count);
end
