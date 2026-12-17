function wpZoomXYAxes(app,event,point)
% Wheel zoom about the pointer; only the scene's XY axes consume scrolling.
    ax=app.SceneAxes;
    if nargin<3
        hit=hittest(app.UIFigure);
        if isempty(hit) || (~isequal(hit,ax) && ~isequal(ancestor(hit,'axes'),ax)), return; end
        position=ax.CurrentPoint; point=position(1,1:2);
    end
    x=ax.XLim; y=ax.YLim;
    if any(~isfinite(point)) || point(1)<x(1) || point(1)>x(2) || point(2)<y(1) || point(2)>y(2), return; end
    factor=1.2^max(-20,min(20,event.VerticalScrollCount));
    ax.XLim=point(1)+(x-point(1))*factor;
    ax.YLim=point(2)+(y-point(2))*factor;
end
