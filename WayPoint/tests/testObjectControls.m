function testObjectControls()
% Per-object settings, selection, duplication, and reorder regression.
    wayPointDir = fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(wayPointDir, 'models'));
    addpath(fullfile(wayPointDir, 'app', 'helpers'));
    addpath(fullfile(wayPointDir, 'plotting'));
    first = WPScene.createObject('pointcloud', 'First', 'Points', [0 0 0;1 2 3]);
    second = WPScene.createObject('pointcloud', 'Second', 'Points', [4 5 6;7 8 9]);
    scene = WPScene({first,second});
    app = makeObjectControlsTestApp(scene);
    guard = onCleanup(@() delete(app.UIFigure)); %#ok<NASGU>
    app.LaserExposureGridLayout.RowHeight = {'1x',20,'1x',20};
    exposureRows = app.LaserExposureGridLayout.RowHeight;
    app.DwellTimeValueLabel.Text = '2.5';
    app.ObjectivePowerValueLabel.Text = '1.2';
    setupObjectControls(app);
    assert(isempty(app.ObjectListBox.Value));
    assert(strcmp(app.AblationSettingsPanel.Visible, 'off'));
    assert(strcmp(app.DwellTimeLabel.Visible, 'on'));
    assert(strcmp(app.DwellTimeValueLabel.Visible, 'on'));
    assert(strcmp(app.ObjectivePowerLabel.Visible, 'on'));
    assert(strcmp(app.ObjectivePowerValueLabel.Visible, 'on'));
    assert(isequal(app.LaserExposureGridLayout.RowHeight, exposureRows));
    assert(strcmp(app.DwellTimeValueLabel.Text, '2.5'));
    assert(strcmp(app.ObjectivePowerValueLabel.Text, '1.2'));
    assert(strcmp(button('WPMoveObjectUp').Enable, 'off'));
    assert(strcmp(button('WPMoveObjectDown').Enable, 'off'));

    select(1);
    assert(strcmp(app.SelectedObjectNameLabel.Text, 'First'));
    assert(strcmp(app.AblationSettingsPanel.Visible, 'on'));
    assert(strcmp(button('WPMoveObjectUp').Enable, 'off'));
    assert(strcmp(button('WPMoveObjectDown').Enable, 'on'));
    fields = objectScanSettingFields();
    defaults = WPScene.defaultScanSettings();
    assert(isequal(scene.hObjects{1}.ScanSettings, defaults));
    assert(numel(fieldnames(defaults)) == 7);
    values = [120,25,.6,2,.5,.75,15];
    scene.hObjects{1}.QuantizationDirty = false;
    for i = 1:size(fields,1)
        control = app.(fields{i,2});
        control.Value = values(i);
        control.ValueChangedFcn(control, []);
        assert(scene.hObjects{1}.ScanSettings.(fields{i,1}) == values(i));
        assert(isequal(scene.hObjects{2}.ScanSettings, defaults));
        if i <= 4, assert(~scene.hObjects{1}.QuantizationDirty); end
    end
    assert(scene.hObjects{1}.QuantizationDirty);
    select(2);
    for i = 1:size(fields,1),assert(app.(fields{i,2}).Value == defaults.(fields{i,1}));end
    select(1);
    for i = 1:size(fields,1),assert(app.(fields{i,2}).Value == values(i));end

    id = scene.hObjects{1}.ID;
    control = button('WPMoveObjectDown');control.ButtonPushedFcn(control, []);
    assert(app.ObjectListBox.Value == 2 && strcmp(scene.hObjects{2}.ID, id));
    assert(strcmp(app.ObjectListBox.Items{2}, '2. First'));
    assert(app.ScanSpeedEditField.Value == 120);
    assert(strcmp(button('WPMoveObjectDown').Enable, 'off'));
    app.LaserPowerEditField.Value = 35;
    app.LaserPowerEditField.ValueChangedFcn(app.LaserPowerEditField, []);
    assert(scene.hObjects{2}.ScanSettings.power_pct == 35);
    assert(scene.hObjects{1}.ScanSettings.power_pct == 0);
    menu = findall(app.ObjectListBox.ContextMenu, 'Tag', 'WPMoveObjectUp');
    menu.MenuSelectedFcn(menu, []);
    assert(app.ObjectListBox.Value == 1 && strcmp(scene.hObjects{1}.ID, id));

    newIndex = duplicateSceneObject(app);
    assert(newIndex == 3 && app.ObjectListBox.Value == 3);
    assert(isequal(scene.hObjects{3}.ScanSettings, scene.hObjects{1}.ScanSettings));
    app.ScanSpeedEditField.Value = 140;
    app.ScanSpeedEditField.ValueChangedFcn(app.ScanSpeedEditField, []);
    assert(scene.hObjects{3}.ScanSettings.scan_speed_mm_s == 140);
    assert(scene.hObjects{1}.ScanSettings.scan_speed_mm_s == 120);
    copyID = scene.hObjects{3}.ID;
    scene.moveObject(3,1);refreshObjectList(app);
    assert(app.ObjectListBox.Value == 1 && strcmp(scene.hObjects{1}.ID,copyID));

    setupObjectControls(app);
    assert(numel(findall(app.UIFigure, 'Tag', 'WPObjectListGrid')) == 1);
    assert(numel(findall(app.UIFigure, 'Tag', 'WPMoveObjectUp')) == 2); % Button and menu.
    assert(app.ObjectListBox.Value == 1);
    clearItem = findall(app.ObjectListBox.ContextMenu, 'Tag', 'WPClearObjectSelection');
    clearItem.MenuSelectedFcn(clearItem, []);
    assert(strcmp(app.AblationSettingsPanel.Visible, 'off'));
    assert(isempty(selectedSceneObjectIndex(app)));
    before = scene.hObjects;
    app.ScanSpeedEditField.Value = 200;
    app.ScanSpeedEditField.ValueChangedFcn(app.ScanSpeedEditField, []);
    assert(isequal(before, scene.hObjects));

    % Invalid model updates are rejected atomically, including partial loads.
    settings = scene.getScanSettings(1);
    for invalid = {-1, NaN, Inf, 101}
        bad = settings;bad.power_pct = invalid{1};
        try
            scene.setScanSettings(1,bad);
            error('Test:MissingError', 'Expected invalid power rejection.');
        catch err
            assert(~strcmp(err.identifier,'Test:MissingError'));
        end
        assert(isequal(settings,scene.getScanSettings(1)));
    end
    partial = WPScene.normalizeScanSettings(struct('power_pct', 10));
    assert(partial.power_pct == 10 && partial.scan_speed_mm_s == 100);
    settings.scan_tile_overlap_um = 0;scene.setScanSettings(1,settings);
    assert(scene.getScanSettings(1).scan_tile_overlap_um == 0);
    % Deleting a selected object must not silently select its replacement index.
    select(1);scene.hObjects(1) = [];refreshObjectList(app);
    assert(isempty(app.ObjectListBox.Value) && strcmp(app.AblationSettingsPanel.Visible,'off'));
    scene.hObjects = {};refreshObjectList(app);
    assert(isempty(app.ObjectListBox.Items));
    fprintf('Per-object settings, validation, selection, duplication, and reorder checks passed\n');

    function select(index)
        app.ObjectListBox.Value = index;
        app.ObjectListBox.ValueChangedFcn(app.ObjectListBox, []);
    end
    function result = button(tag)
        result = findall(app.UIFigure, 'Type', 'uibutton', 'Tag', tag);
        assert(isscalar(result));
    end
end
