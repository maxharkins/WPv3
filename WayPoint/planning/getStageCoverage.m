function [centers, info] = getStageCoverage(rectangles, fieldSize, overlap, layout, startXY)
% Cover physical XY rectangle bounds across all Z layers with square fields.
% Grid layout preserves a serpentine regular grid. Adaptive layout greedily
% covers area, prunes redundant fields, and orders an open stage route.
    rectangles=validateRectangles(rectangles);
    validateattributes(fieldSize,{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(overlap,{'numeric'},{'scalar','real','finite','nonnegative','<',fieldSize});
    if nargin<4,layout='adaptive';end
    layout=validatestring(layout,{'grid','adaptive'});
    if nargin<5,startXY=[0 0];end
    validateattributes(startXY,{'numeric'},{'vector','numel',2,'real','finite'});
    centers=zeros(0,2);info=struct('Layout',layout,'CandidateCount',0,'TileCount',0,'UncoveredArea_um2',0);
    if isempty(rectangles),return;end
    region=rectangleSet('union',rectangles,[]);
    lo=min(region(:,1:2),[],1);hi=max(region(:,3:4),[],1);usable=fieldSize-overlap;
    coarse=gridCenters(lo,hi,usable,1);
    if strcmp(layout,'grid')
        % Physical fields have exact requested overlap on a regular lattice.
        centers=gridCenters(lo,hi,fieldSize,1,usable);
        info.CandidateCount=size(centers,1);
    else
        fine=coarse;
        counts=max(1,ceil(max(0,hi-lo-usable)/(usable/2))+1);
        if prod(counts)<=6000,fine=gridCenters(lo,hi,usable,2);end
        candidates=unique([coarse;fine;(lo+hi)/2],'rows','stable');
        boxes=[candidates-usable/2 candidates+usable/2];
        remaining=region;chosen=[];
        while ~isempty(remaining)
            scores=zeros(size(boxes,1),1);
            for k=1:numel(scores)
                pieces=rectangleSet('intersect',remaining,boxes(k,:));
                scores(k)=sum(prod(pieces(:,3:4)-pieces(:,1:2),2));
            end
            [score,k]=max(scores);
            if isempty(score)||score<=0,error('WPPlan:CoverageGap','Candidate fields leave uncovered geometry.');end
            chosen(end+1)=k; %#ok<AGROW>
            remaining=rectangleSet('subtract',remaining,boxes(k,:));
        end
        chosen=prune(chosen,boxes,region);
        [~,baseline]=ismember(coarse,candidates,'rows');baseline=prune(baseline.',boxes,region);
        if numel(baseline)<numel(chosen),chosen=baseline;end
        centers=getStageOrder(candidates(chosen,:),startXY);
        info.CandidateCount=size(candidates,1);
    end
    coverageSize=fieldSize;
    if strcmp(layout,'adaptive'),coverageSize=usable;end
    gap=rectangleSet('subtract',region,[centers-coverageSize/2 centers+coverageSize/2]);
    info.UncoveredArea_um2=sum(prod(gap(:,3:4)-gap(:,1:2),2));
    if ~isempty(gap),error('WPPlan:CoverageGap','Selected fields leave uncovered geometry.');end
    info.TileCount=size(centers,1);
end
function ids=prune(ids,boxes,region)
    for j=numel(ids):-1:1
        others=ids;others(j)=[];
        if isempty(rectangleSet('subtract',region,boxes(others,:))),ids(j)=[];end
    end
end
function centers=gridCenters(lo,hi,span,subdivisions,pitch)
    if nargin<5,pitch=span/subdivisions;end
    count=max(1,ceil(max(0,hi-lo-span)/pitch)+1);
    first=(lo+hi)/2-(count-1)*pitch/2;centers=zeros(prod(count),2);index=0;
    for y=1:count(2)
        xs=1:count(1);if mod(y,2)==0,xs=fliplr(xs);end
        for x=xs
            index=index+1;centers(index,:)=first+([x y]-1)*pitch;
        end
    end
end
