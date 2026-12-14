function wpStageDisplayTick(displayTimer,~,app,client)
% Named timer entry point: independent of the initializer's anonymous closure.
    if ~isvalid(app) || ~isvalid(client) || ~isgraphics(app.UIFigure)
        if isvalid(displayTimer), stop(displayTimer); delete(displayTimer); end
        return;
    end
    if wpStageDisplayPaused(app),return;end
    wpRefreshStageDisplay(app,client);
end
