function wpStagePositionEdited(app,text)
% User commits an absolute XY request; measured position remains separate.
    setappdata(app.UIFigure,'WPStagePositionEditing',false);
    try
        client=wpGetStageClient(app);client.assertReady();
        target=wpParseStageTarget(text,client.Latest.reported_xy_um);
        movementRequest(app,'stage',target);
    catch ME
        uialert(app.UIFigure,ME.message,'XY movement');
    end
end
