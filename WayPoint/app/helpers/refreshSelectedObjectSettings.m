function refreshSelectedObjectSettings(hWP)
    % ------------------------------------------------------------
    % Display only the currently selected object's parameters
    % ------------------------------------------------------------
    index = selectedSceneObjectIndex(hWP);
    if isempty(index)
        hWP.SelectedObjectNameLabel.Text = '';
        hWP.AblationSettingsPanel.Visible = 'off';
        return;
    end
    object = hWP.hScene.hObjects{index};
    settings = hWP.hScene.getScanSettings(index);
    fields = objectScanSettingFields();
    for i = 1:size(fields,1)
        control = hWP.(fields{i,2});
        control.Value = settings.(fields{i,1});
        setappdata(control, 'WPObjectID', object.ID);
    end
    refreshObjectivePower(hWP);
    hWP.SelectedObjectNameLabel.Text = object.Name;
    hWP.AblationSettingsPanel.Visible = 'on';
end
