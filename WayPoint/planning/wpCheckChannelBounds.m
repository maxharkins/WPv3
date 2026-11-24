function wpCheckChannelBounds(plan,bounds)
    xy=vertcat(plan.Tiles.XY);
    if isempty(bounds),return;end % No optional software travel box configured.
    if numel(bounds)~=4,error('WPChannel:Bounds','Stage software bounds are unknown.');end
    bad=find(xy(:,1)<bounds(1)+10 | xy(:,1)>bounds(2)-10 | xy(:,2)<bounds(3)+10 | xy(:,2)>bounds(4)-10,1);
    if ~isempty(bad)
        error('WPChannel:Bounds',['Waypoint %d (%g,%g) is outside X [%g,%g], Y [%g,%g] um. ' ...
            'An optional service travel box is enabled; review the service launch configuration.'],bad,xy(bad,1),xy(bad,2),bounds);
    end
end
