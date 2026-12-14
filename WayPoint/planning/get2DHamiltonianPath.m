function [orderedXY, order, info] = get2DHamiltonianPath(points, startXY, options)
%GET2DHAMILTONIANPATH Fast open 2D visit route using nanoflann and bounded 2-opt.
% [orderedXY, order, info] = get2DHamiltonianPath(points)
% [orderedXY, order, info] = get2DHamiltonianPath(points, startXY, ...
%     ImprovePasses=2, Window=32)
% points: full real Nx2 single/double. All units are preserved.
% startXY: optional XY position, not an extra point to visit. The closest
% input point is visited first. Default: leftmost point, uppermost on ties.
% Duplicate rows remain distinct visits. First visit is pinned during 2-opt.
% order: Nx1 one-based original row indices; orderedXY = points(order,:).
% No closing return edge, galvo scan lines, or global optimality guarantee.
% ImprovePasses=0 disables 2-opt; Window bounds each reversal (default 32).
    arguments
        points {mustBeNumeric, mustBeReal}
        startXY = []
        options.ImprovePasses (1,1) double {mustBeInteger,mustBeGreaterThanOrEqual(options.ImprovePasses,0),mustBeLessThanOrEqual(options.ImprovePasses,5)} = 2
        options.Window (1,1) double {mustBeInteger,mustBeGreaterThanOrEqual(options.Window,0),mustBeLessThanOrEqual(options.Window,128)} = 32
    end
    validateattributes(points,{'single','double'},{'2d','ncols',2,'finite','nonsparse'});
    if ~isempty(startXY)
        validateattributes(startXY,{'numeric'},{'vector','numel',2,'real','finite','nonsparse'});
        startXY=reshape(double(startXY),1,2);
    end
    if isempty(points)
        order=zeros(0,1);orderedXY=points;
        stats=zeros(1,5);
    else
        if exist('wpVisitOrder2DNative','file')~=3
            error('WPRoute:NotBuilt',['Build the nanoflann MEX backend first. See ', ...
                'WayPoint/native/visitorder2d/README.md.']);
        end
        [order,stats]=wpVisitOrder2DNative(double(points),double(startXY),options.ImprovePasses,options.Window);
        orderedXY=points(order,:);
    end
    if nargout>=3
        info=struct('Algorithm','nanoflann 2D nearest-unvisited + bounded 2-opt', ...
            'PointCount',size(points,1),'PathLength',stats(1), ...
            'InitialPathLength',stats(2),'StartTravel',stats(3), ...
            'NativeTime_s',stats(4),'TreeRebuilds',stats(5), ...
            'ImprovePasses',options.ImprovePasses,'Window',options.Window);
    end
end
