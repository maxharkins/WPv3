function [paths,counts,turnLength]=wpPolygonRasterPaths(segments,polygon)
% Follow adjacent rows within each branch rather than jumping across notches.
    segments=sortrows(segments,[2 1]);
    [ys,~,row]=unique(segments(:,2));
    unused=true(size(row));paths={};counts=[];turnLength=0;
    while any(unused)
        index=find(unused,1);unused(index)=false;
        path=[segments(index,1:2);segments(index,3:4)];count=1;
        currentRow=row(index);
        while currentRow<numel(ys)
            candidates=find(unused & row==currentRow+1);
            best=0;bestDistance=Inf;bestLine=[];
            for candidate=candidates.'
                endpoints=[segments(candidate,1:2);segments(candidate,3:4)];
                for direction=1:2
                    ordered=endpoints([direction 3-direction],:);
                    distance=norm(ordered(1,:)-path(end,:));
                    if distance<bestDistance && wpPolygonContainsSegment(polygon,[path(end,:);ordered(1,:)])
                        best=candidate;bestDistance=distance;bestLine=ordered;
                    end
                end
            end
            if best==0,break;end
            unused(best)=false;path=[path;bestLine]; %#ok<AGROW>
            count=count+1;currentRow=currentRow+1;turnLength=turnLength+bestDistance;
        end
        paths{end+1}=path;counts(end+1)=count; %#ok<AGROW>
    end
end
