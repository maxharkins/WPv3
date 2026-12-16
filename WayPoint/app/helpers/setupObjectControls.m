function setupObjectControls(hWP)
    % ------------------------------------------------------------
    % Wire the selected object's scan settings
    % ------------------------------------------------------------
    fields = objectScanSettingFields();
    for i = 1:size(fields,1)
        name = fields{i,1};
        control = hWP.(fields{i,2});
        control.Limits = [0 Inf];
        control.LowerLimitInclusive = 'on';
        if strcmp(name, 'power_pct')
            control.Limits = [0 100];
        elseif ~strcmp(name, 'scan_tile_overlap_um')
            % Load a valid starting value before excluding zero.
            if control.Value <= 0, control.Value = 1; end
            control.LowerLimitInclusive = 'off';
        end
        control.ValueChangedFcn = @(source,~) updateObjectScanSetting(hWP, name, source);
    end
    % ------------------------------------------------------------
    % Place reorder buttons below the object list
    % ------------------------------------------------------------
    list = hWP.ObjectListBox;
    if ~isappdata(list, 'WPReorderControls') || ...
            ~isgraphics(getappdata(list, 'WPReorderControls'))
        parent = list.Parent;
        row = list.Layout.Row;
        column = list.Layout.Column;
        grid = uigridlayout(parent, [2 2]);
        grid.Tag = 'WPObjectListGrid';
        grid.RowHeight = {'1x',26};
        grid.ColumnWidth = {'1x','1x'};
        grid.Padding = [0 0 0 0];
        grid.RowSpacing = 4;
        grid.Layout.Row = row;
        grid.Layout.Column = column;
        list.Parent = grid;
        list.Layout.Row = 1;
        list.Layout.Column = [1 2];
        up = uibutton(grid, 'Text', 'Move Up', 'Tag', 'WPMoveObjectUp', ...
            'ButtonPushedFcn', @(~,~) moveSceneObject(hWP, -1));
        up.Layout.Row = 2; up.Layout.Column = 1;
        down = uibutton(grid, 'Text', 'Move Down', 'Tag', 'WPMoveObjectDown', ...
            'ButtonPushedFcn', @(~,~) moveSceneObject(hWP, 1));
        down.Layout.Row = 2; down.Layout.Column = 2;
        setappdata(list, 'WPReorderControls', grid);
    end

    % ------------------------------------------------------------
    % Keep duplicate, reorder, and clear-selection actions together
    % ------------------------------------------------------------
    setupObjectDuplication(hWP);
    menu = list.ContextMenu;
    list.ValueChangedFcn = @(~,~) selectFromList(hWP);
    if isempty(findall(menu,'Tag','WPTranslateObject'))
        uimenu(menu,'Text','Move in XYZ…','Tag','WPTranslateObject', ...
            'MenuSelectedFcn',@(~,~)translateSceneObject(hWP));
    end
    if isempty(findall(menu, 'Tag', 'WPMoveObjectUp'))
        uimenu(menu, 'Text', 'Move Up', 'Tag', 'WPMoveObjectUp', ...
            'Separator', 'on', 'MenuSelectedFcn', @(~,~) moveSceneObject(hWP, -1));
        uimenu(menu, 'Text', 'Move Down', 'Tag', 'WPMoveObjectDown', ...
            'MenuSelectedFcn', @(~,~) moveSceneObject(hWP, 1));
        uimenu(menu, 'Text', 'Clear Selection', 'Tag', 'WPClearObjectSelection', ...
            'Separator', 'on', 'MenuSelectedFcn', @(~,~) refreshObjectList(hWP, []));
    end
    refreshObjectList(hWP);
end

function selectFromList(app)
    refreshObjectList(app,app.ObjectListBox.Value);
    refreshPlot(app);
end
