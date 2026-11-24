function moveId = movementRequest(app, object, globalDest, varargin)
    % object is 'stage', 'nodes', or 'cassette' (cassette not set up yet).
    % globalDest is [x y z].
    moveId = '';
    if strcmp(object, 'stage')
        moveId = moveStage(app, globalDest, varargin{:});
    elseif strcmp(object, 'mask')
        app.hMask.Position = globalDest;
        app.hMask = app.hMask.UpdateGeometry;
        refreshPlot(app);
    end
end
