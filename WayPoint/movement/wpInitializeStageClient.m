function wpInitializeStageClient(app,port)
    if nargin < 2, port=49305; end
    if port==49305, wpEnsureStageService(); end
    previous = getappdata(app.UIFigure,'WPStageClient');
    if ~isempty(previous) && isvalid(previous), delete(previous); end
    previousTimer = getappdata(app.UIFigure,'WPStageDisplayTimer');
    if ~isempty(previousTimer) && isvalid(previousTimer), stop(previousTimer); delete(previousTimer); end
    client = WPStageClient('127.0.0.1',port);
    setappdata(app.UIFigure,'WPStageClient',client);
    menu = uicontextmenu(app.UIFigure);
    uimenu(menu,'Text','Move XY to...','MenuSelectedFcn',@(~,~)wpStageMoveDialog(app));
    uimenu(menu,'Text','Stop XY stage','MenuSelectedFcn',@(~,~)wpStopStage(app));
    uimenu(menu,'Text','Two-point channel ablation...','MenuSelectedFcn',@(~,~)wpOpenChannelPlanner(app));
    uimenu(menu,'Text','Design workspace...','MenuSelectedFcn',@(~,~)wpOpenDesignWorkspace(app));
    app.Stage_Position_Edit_Field.ContextMenu = menu;
    app.Stage_Position_Edit_Field.Editable = 'on';
    app.Stage_Position_Edit_Field.FontName = 'Consolas';
    app.Stage_Position_Edit_Field.FontSize = 11;
    app.Stage_Position_Edit_Field.FontWeight = 'normal';
    app.Stage_Position_Edit_Field.HorizontalAlignment = 'left';
    app.Stage_Position_Edit_Field.ValueChangingFcn = @(~,~)setappdata(app.UIFigure,'WPStagePositionEditing',true);
    app.Stage_Position_Edit_Field.ValueChangedFcn = @(src,~)wpStagePositionEdited(app,src.Value);
    app.Settings.StageSettle_ms = 100;
    displayTimer = timer('ExecutionMode','fixedSpacing','Period',0.25,'StartDelay',1, ...
        'BusyMode','drop','Name','WP stage display', ...
        'TimerFcn',{@wpStageDisplayTick,app,client});
    setappdata(app.UIFigure,'WPStageDisplayTimer',displayTimer);
    destruction = addlistener(app.UIFigure,'ObjectBeingDestroyed',@(~,~)cleanup(client,displayTimer));
    setappdata(app.UIFigure,'WPStageCleanupListener',destruction);
    start(displayTimer);
end
function cleanup(client,displayTimer)
    if isvalid(displayTimer), stop(displayTimer); delete(displayTimer); end
    if isvalid(client), delete(client); end
end
