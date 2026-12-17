function [centers, info] = getStageCoverage(rectangles, fieldSize, overlap, layout, startXY)
% Cover geometry with FOVs: native set covering for scanning, grid for mosaics.
    rectangles=validateRectangles(rectangles);
    validateattributes(fieldSize,{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(overlap,{'numeric'},{'scalar','real','finite','nonnegative','<',fieldSize});
    if nargin<4,layout='adaptive';end
    layout=validatestring(layout,{'grid','adaptive'});
    if nargin<5,startXY=[];end
    if ~isempty(startXY)
        validateattributes(startXY,{'numeric'},{'vector','numel',2,'real','finite'});
    end
    centers=zeros(0,2);
    info=struct('Layout',layout,'CandidateCount',0,'TileCount',0,'UncoveredArea_um2',0);
    if isempty(rectangles),return;end
    if strcmp(layout,'adaptive')
        span=fieldSize-overlap;
        [centers,stats]=solveStageCover(rectangles,span);
        if any(centers(:)~=round(centers(:)))
            assert(span>1,'WPPlan:StageResolution','Field core must exceed the 1 um XY encoder step.');
            % Reserve half an encoder step on each side before rounding.
            % Thus every solved core remains inside its rounded physical core.
            [centers,stats]=solveStageCover(rectangles,span-1);
        end
        centers=unique(round(centers),'rows','stable');
        info.CandidateCount=stats(1);info.TargetBinCount=stats(2);
        info.NativeTime_s=stats(3);info.Solver='SetCoveringSolver';
        % Linearithmic ordering, starting at the uppermost leftmost field.
        [centers,~]=sortrows(centers,[1 -2]);
        boundaries=[1;find(diff(centers(:,1))~=0)+1;size(centers,1)+1];
        for i=2:2:numel(boundaries)-1
            indices=boundaries(i):boundaries(i+1)-1;
            centers(indices,:)=flipud(centers(indices,:));
        end
        if ~isempty(startXY) && norm(centers(end,:)-reshape(startXY,1,2))<norm(centers(1,:)-reshape(startXY,1,2))
            centers=flipud(centers);
        end
    else
        % Regular serpentine imaging grid, independent of scanning selection.
        lo=min(rectangles(:,1:2),[],1);hi=max(rectangles(:,3:4),[],1);
        pitch=fieldSize-overlap;
        count=max(1,ceil(max(0,hi-lo-fieldSize)/pitch)+1);
        first=(lo+hi)/2-(count-1)*pitch/2;
        centers=zeros(prod(count),2);index=0;
        for y=1:count(2)
            xs=1:count(1);if mod(y,2)==0,xs=fliplr(xs);end
            for x=xs
                index=index+1;centers(index,:)=first+([x y]-1)*pitch;
            end
        end
        if any(centers(:)~=round(centers(:)))
            assert(fieldSize-overlap>1,'WPPlan:StageResolution','Field core must exceed the 1 um XY encoder step.');
            pitch=fieldSize-overlap-1;
            count=max(1,ceil(max(0,hi-lo-(fieldSize-1))/pitch)+1);
            first=(lo+hi)/2-(count-1)*pitch/2;
            centers=zeros(prod(count),2);index=0;
            for y=1:count(2)
                xs=1:count(1); if mod(y,2)==0,xs=fliplr(xs);end
                for x=xs
                    index=index+1;centers(index,:)=round(first+([x y]-1)*pitch);
                end
            end
            centers=unique(centers,'rows','stable');
        end
        info.CandidateCount=size(centers,1);
    end
    info.TileCount=size(centers,1);
end
