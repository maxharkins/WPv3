function inside=wpPolygonContainsSegment(polygon,line)
% Test every boundary-delimited interval, including turns on polygon edges.
    tolerance=1e-7;
    a=line(1,:);d=line(2,:)-a;length2=sum(d.^2);
    if ~isstruct(polygon),polygon=wpPolygonBoundaryData(polygon);end
    first=polygon.First;last=polygon.Last;edge=polygon.Edge;
    cross2=@(u,v)u(:,1).*v(:,2)-u(:,2).*v(:,1);
    denominator=cross2(repmat(d,size(edge,1),1),edge);
    delta=first-a;
    usable=abs(denominator)>1e-14*max(1,sqrt(length2)*vecnorm(edge,2,2));
    t=cross2(delta,edge)./denominator;
    u=cross2(delta,repmat(d,size(edge,1),1))./denominator;
    cuts=[0;1;t(usable & t>0 & t<1 & u>=0 & u<=1)];
    if length2>0
        projected=sum(delta.*d,2)/length2;
        distance=abs(cross2(delta,repmat(d,size(edge,1),1)))/sqrt(length2);
        cuts=[cuts;projected(distance<=tolerance & projected>0 & projected<1)];
    end
    cuts=unique(cuts);
    points=a+((cuts(1:end-1)+cuts(2:end))/2).*d;
    for k=1:size(points,1)
        % Ray parity on cached edges, restricted to edges straddling this Y.
        active=(first(:,2)>points(k,2))~=(last(:,2)>points(k,2));
        crossing=first(active,1)+(points(k,2)-first(active,2)).*edge(active,1)./edge(active,2);
        if mod(nnz(crossing>points(k,1)),2),continue;end
        fraction=sum((points(k,:)-first).*edge,2)./sum(edge.^2,2);
        nearest=first+max(0,min(1,fraction)).*edge;
        if ~any(vecnorm(nearest-points(k,:),2,2)<=tolerance),inside=false;return;end
    end
    inside=true;
end
