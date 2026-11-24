function client = wpGetStageClient(app)
% Store client lifetime in the WP window without editing the .mlapp schema.
    client = getappdata(app.UIFigure,'WPStageClient');
    if isempty(client) || ~isvalid(client)
        error('WPStage:Unavailable','WP stage client unavailable. Restart WP or call wpInitializeStageClient.');
    end
end
