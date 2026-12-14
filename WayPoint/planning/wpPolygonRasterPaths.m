function [paths,counts,turnLength]=wpPolygonRasterPaths(segments,polygon)
% Follow adjacent rows within each branch rather than jumping across notches.
    segments=sortrows(segments,[2 1]);
    [ys,~,row]=unique(segments(:,2));
    unused=true(size(row));n=size(segments,1);
    paths=cell(1,n);counts=zeros(1,n);turnLength=0;pathCount=0;
    if n==0,return;end
    boundary=wpPolygonBoundaryData(polygon);
    offsets=[1;1+cumsum(accumarray(row,1))];
    buffer=zeros(2*n,2);
    for index=1:n
        if ~unused(index),continue;end
        unused(index)=false;
        buffer(1:2,:)=[segments(index,1:2);segments(index,3:4)];count=1;
        currentRow=row(index);
        while currentRow<numel(ys)
            candidates=offsets(currentRow+1):offsets(currentRow+2)-1;
            candidates=candidates(unused(candidates));
            best=0;bestDistance=Inf;bestLine=[];
            for candidate=candidates(:).'
                endpoints=[segments(candidate,1:2);segments(candidate,3:4)];
                for direction=1:2
                    ordered=endpoints([direction 3-direction],:);
                    distance=norm(ordered(1,:)-buffer(2*count,:));
                    if distance<bestDistance && wpPolygonContainsSegment(boundary,[buffer(2*count,:);ordered(1,:)])
                        best=candidate;bestDistance=distance;bestLine=ordered;
                    end
                end
            end
            if best==0,break;end
            unused(best)=false;buffer(2*count+(1:2),:)=bestLine;
            count=count+1;currentRow=currentRow+1;turnLength=turnLength+bestDistance;
        end
        pathCount=pathCount+1;paths{pathCount}=buffer(1:2*count,:);counts(pathCount)=count;
    end
    paths=paths(1:pathCount);counts=counts(1:pathCount);
end
