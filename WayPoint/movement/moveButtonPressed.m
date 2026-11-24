function moveButtonPressed(app, object, direction, magnitude)
    % object is 'stage', 'nodes', or 'cassette' (cassette not set up yet).
    % direction is 'left', 'right', 'forward', 'backward', 'up', 'down'.
    % magnitude is a positive scalar (microns).

    switch direction
        case 'right';       unitVector = [ 1  0  0];
        case 'left';        unitVector = [-1  0  0];
        case 'forward';     unitVector = [ 0  1  0];
        case 'backward';    unitVector = [ 0 -1  0];
        case 'up';          unitVector = [ 0  0 -1];
        case 'down';        unitVector = [ 0  0  1];
    end

    relativeDest = magnitude * unitVector;
    
    if strcmpi(object, 'mask')
        globalDest = app.hMask.Position + relativeDest;
    elseif strcmpi(object, 'stage')
        if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)
            error('WPStage:ScanActive','Manual XY moves are disabled during a WP scan.');
        end
        if relativeDest(3) ~= 0
            error('WPStage:XYOnly','The Prior service controls XY only. Use the separate Z controls.');
        end
        client = wpGetStageClient(app);
        client.queueJog(relativeDest(1:2),app.Settings.StageSettle_ms);
        return;
    end
        
    movementRequest(app, object, globalDest);

end
