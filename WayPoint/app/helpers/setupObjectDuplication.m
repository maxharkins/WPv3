function setupObjectDuplication(hWP)
    % ------------------------------------------------------------
    % Add the duplicate action to the object list
    % ------------------------------------------------------------
    menu = hWP.ObjectListBox.ContextMenu;
    if isempty(menu) || ~isgraphics(menu)
        menu = uicontextmenu(hWP.UIFigure);
        hWP.ObjectListBox.ContextMenu = menu;
    end
    if isempty(findall(menu, 'Tag', 'WPDuplicateObject'))
        uimenu(menu, 'Text', 'Duplicate selected object', ...
            'Tag', 'WPDuplicateObject', ...
            'MenuSelectedFcn', @(~,~) duplicateSceneObject(hWP));
    end
    hWP.ObjectListBox.ValueChangedFcn = @(source,~) refreshObjectList(hWP, source.Value);
    refreshObjectList(hWP);
end
