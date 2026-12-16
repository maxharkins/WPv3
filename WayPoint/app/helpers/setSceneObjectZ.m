function setSceneObjectZ(app)
% Absolute placement of a selected surface or center in scene coordinates.
    index = selectedSceneObjectIndex(app);
    if isempty(index), return; end
    id = app.hScene.objectID(index);
    panel = uifigure('Name','Object Z placement','Position',[300 300 370 210], ...
        'WindowStyle','modal','Resize','off');
    grid = uigridlayout(panel,[2 3]);
    grid.RowHeight = {'1x',32}; grid.ColumnWidth = {145,30,'1x'};
    group = uibuttongroup(grid,'BorderType','none');
    group.Layout.Row=1; group.Layout.Column=1;
    names = {'Superficial','Center','Deep'};
    for k=1:3
        button = uiradiobutton(group,'Text',names{k}, ...
            'Position',[8 108-(k-1)*36 130 25],'UserData',k);
        if k==2, group.SelectedObject=button; end
    end
    label=uilabel(grid,'Text','at'); label.Layout.Row=1; label.Layout.Column=2;
    z = sceneObjectZReferences(app.hScene.hObjects{index});
    value = uieditfield(grid,'numeric','Value',z(2),'Tag','WPAbsoluteZ');
    value.Layout.Row=1; value.Layout.Column=3;
    value.Tooltip='Absolute Z position (µm)';
    group.SelectionChangedFcn=@referenceChanged;
    label=uilabel(grid,'Text','Z (µm)'); label.Layout.Row=2; label.Layout.Column=1;
    apply=uibutton(grid,'Text','Set Z','ButtonPushedFcn',@applyZ);
    apply.Layout.Row=2; apply.Layout.Column=3;
    function referenceChanged(~,~)
        current = app.hScene.objectIndex(id);
        if isempty(current), delete(panel); return; end
        z = sceneObjectZReferences(app.hScene.hObjects{current});
        value.Value = z(group.SelectedObject.UserData);
    end
    function applyZ(~,~)
        current = app.hScene.objectIndex(id);
        if isempty(current), delete(panel); return; end
        z = sceneObjectZReferences(app.hScene.hObjects{current});
        refreshObjectList(app,current);
        try
            translateSceneObject(app,[0 0 value.Value-z(group.SelectedObject.UserData)]);
            delete(panel);
        catch err
            uialert(panel,err.message,'Object placement');
        end
    end
end
