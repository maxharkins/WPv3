function [tiles, windows, rectanglesCenterWH_um] = getTileRectangles(rectangles, centers, fieldSize, overlap)
% Assign rectangles to fields; output bounds are relative to field centers.
% Third output: cells of [centerX centerY width height], also in center-relative microns.
% Zero overlap exposes each region once. Positive overlap expands exclusive
% conservative cores by half the requested seam width in both axes.
    rectangles=validateRectangles(rectangles);
    validateattributes(centers,{'numeric'},{'2d','ncols',2,'real','finite'});
    validateattributes(fieldSize,{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(overlap,{'numeric'},{'scalar','real','finite','nonnegative','<',fieldSize});
    cores=[centers-(fieldSize-overlap)/2 centers+(fieldSize-overlap)/2];
    fields=[centers-fieldSize/2 centers+fieldSize/2];
    tiles=cell(size(centers,1),1);windows=tiles;
    for t=1:numel(tiles)
        pieces=rectangleSet('subtract',cores(t,:),cores(1:t-1,:));
        pieces=pieces+[-1 -1 1 1]*overlap/2;
        windows{t}=rectangleSet('intersect',pieces,fields(t,:));
        clipped=rectangleSet('intersect',rectangles,windows{t});
        tiles{t}=clipped-[centers(t,:) centers(t,:)];
    end
    remaining=rectangles;
    for t=1:numel(windows),remaining=rectangleSet('subtract',remaining,windows{t});end
    if ~isempty(remaining),error('WPPlan:CoverageGap','Exposure windows leave uncovered rectangles.');end
    if nargout>=3
        rectanglesCenterWH_um=cell(size(tiles));
        for t=1:numel(tiles)
            bounds=tiles{t};
            rectanglesCenterWH_um{t}=[(bounds(:,1:2)+bounds(:,3:4))/2 bounds(:,3:4)-bounds(:,1:2)];
        end
    end
end
