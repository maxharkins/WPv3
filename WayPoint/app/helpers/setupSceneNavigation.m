function setupSceneNavigation(app)
% Native UIAxes navigation handles real wheel/drag events in App Designer.
% Safe to call on an already-open hWP; no acquisition or hardware changes.
    ax=app.SceneAxes;
    limits=[ax.XLim ax.YLim];
    % A figure wheel callback intercepts events before native axes interactions.
    app.UIFigure.WindowScrollWheelFcn=[];
    enableDefaultInteractivity(ax);
    ax.Interactions=[panInteraction zoomInteraction];
    toolbar=axtoolbar(ax,{'pan','zoomin','zoomout','restoreview'});
    toolbar.Visible='on';
    set(ax,'XLim',limits(1:2),'YLim',limits(3:4));
end
