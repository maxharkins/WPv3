function wpRefreshStageDisplay(app,client)
% Display-only path, capped at 4 Hz. Never calls refreshPlot or reads hardware.
    if ~isvalid(app) || ~isgraphics(app.UIFigure) || ~isvalid(client), return; end
    displayClock=tic;
    client.pump(); % Consume queued telemetry even if the receive timer ran late.
    [fresh,state] = client.isFresh(1000); % Display the snapshot actually checked.
    if fresh
        xy = state.reported_xy_um(:).';
        app.hStage.Position(1:2) = xy;
        if state.moving, indicator = 'moving'; else, indicator = 'idle'; end
        if ~state.motion_enabled, indicator = [indicator ' / read-only']; end
        text = sprintf('X %11.6g Y %11.6g um | %-6s',xy(1),xy(2),indicator);
        if ~state.moving && (~isequal(app.hStage.DisplayedPosition,app.hStage.Position) || ...
                isempty(app.hStage.Plot) || ~isgraphics(app.hStage.Plot) || ...
                strcmp(app.hStage.Plot.Visible,'off'))
            outlineClock=tic;
            app.hStage = app.hStage.UpdateStagePlot(app);
            setappdata(app.UIFigure,'WPLastStageOutline_ms',1000*toc(outlineClock));
        end
    else
        if client.isConnected() && ~isempty(fieldnames(state)) && state.connected
            text = 'XY telemetry delayed / stale (last outline retained)';
        else
            text = 'XY unknown - stage service or controller disconnected';
        end
    end
    if ~isequal(getappdata(app.UIFigure,'WPStagePositionEditing'),true) && ...
            ~strcmp(app.Stage_Position_Edit_Field.Value,text)
        app.Stage_Position_Edit_Field.Value = text;
    end
    tooltip = client.LastFault;
    if ~isempty(fieldnames(state)) && numel(state.target_xy_um) == 2
        tooltip = sprintf('Requested target: X %g, Y %g um. %s',state.target_xy_um(1),state.target_xy_um(2),tooltip);
    end
    tooltip = ['Edit X/Y and press Enter. X=8356 or Y=-8839 changes only that axis; (x,y) changes both. Units: um. ' tooltip];
    if ~strcmp(app.Stage_Position_Edit_Field.Tooltip,tooltip), app.Stage_Position_Edit_Field.Tooltip = tooltip; end
    setappdata(app.UIFigure,'WPLastStageDisplay_ms',1000*toc(displayClock));
end
