function [points,s]=wpPathArcLength(points)
% Remove vertices whose cumulative arc length cannot advance at double precision.
    s=[0;cumsum(hypot(diff(points(:,1)),diff(points(:,2))))];
    keep=[true;diff(s)>0];
    points=points(keep,:);s=s(keep);
    assert(numel(s)>=2 && s(end)>0,'WPScan:Empty','Path has no length.');
end
