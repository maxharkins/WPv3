function updateObjectScanSetting(hWP, name, control)
    % ------------------------------------------------------------
    % Save accepted edits only to the object bound to this panel
    % ------------------------------------------------------------
    index = selectedSceneObjectIndex(hWP);
    if isempty(index), return; end
    id = hWP.hScene.objectID(index);
    if ~strcmp(id, getappdata(control, 'WPObjectID'))
        refreshSelectedObjectSettings(hWP);
        return;
    end
    settings = hWP.hScene.getScanSettings(index);
    previous = settings;
    settings.(name) = control.Value;
    try
        hWP.hScene.setScanSettings(index, settings);
        if strcmp(name, 'power_pct'), refreshObjectivePower(hWP); end
    catch err
        control.Value = previous.(name);
        uialert(hWP.UIFigure, err.message, 'Invalid scan setting');
        return;
    end
end
