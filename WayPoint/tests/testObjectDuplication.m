function testObjectDuplication()
% Scene and UI regression without ScanImage or hardware.
    wayPointDir = fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(wayPointDir, 'models'));
    addpath(fullfile(wayPointDir, 'app', 'helpers'));
    addpath(fullfile(wayPointDir, 'plotting'));

    object = WPScene.createObject('pointcloud', 'Example', ...
        'Points', [1 2 3;4 5 6]);
    object.Position_um = [10 20 30];
    object.ScanSettings = struct('scan_speed_mm_s', 100, 'power_pct', 20, ...
        'scan_hatch_spacing_um', .4, 'scan_z_spacing_um', 1, ...
        'slice_xy_resolution_um', 1, 'slice_z_resolution_um', 1, ...
        'scan_tile_overlap_um', 10);
    scene = WPScene(object);
    copyIndex = scene.duplicateObject(1);
    original = scene.hObjects{1};
    copy = scene.hObjects{copyIndex};
    assert(copyIndex == 2 && ~strcmp(original.ID, copy.ID));
    assert(strcmp(copy.Name, 'Example copy'));
    assert(isequal(rmfield(copy, {'ID','Name'}), rmfield(original, {'ID','Name'})));
    scene.hObjects{2}.Points(1,1) = 99;
    scene.hObjects{2}.Position_um(1) = 50;
    scene.hObjects{2}.ScanSettings.power_pct = 70;
    assert(isequal(scene.hObjects{1}, original));
    scene.duplicateObject(1);
    assert(strcmp(scene.hObjects{3}.Name, 'Example copy 2'));
    try
        scene.addObjects(original);
        error('Test:MissingError', 'Expected duplicate ID rejection.');
    catch err
        assert(strcmp(err.identifier, 'WPScene:DuplicateID'));
    end
    assert(numel(scene.hObjects) == 3);

    app = makeObjectControlsTestApp(scene);
    guard = onCleanup(@() delete(app.UIFigure)); %#ok<NASGU>
    setupObjectDuplication(app);
    assert(strcmp(app.AblationSettingsPanel.Visible, 'off'));
    refreshObjectList(app, 1);
    assert(strcmp(app.ObjectListBox.Items{1}, '1. Example'));
    assert(strcmp(app.SelectedObjectNameLabel.Text, 'Example'));
    item = findall(app.ObjectListBox.ContextMenu, 'Tag', 'WPDuplicateObject');
    item.MenuSelectedFcn(item, []);
    assert(numel(scene.hObjects) == 4 && app.ObjectListBox.Value == 4);
    assert(strcmp(app.ObjectListBox.Items{4}, '4. Example copy 3'));
    assert(isequal(scene.hObjects{4}.Points, original.Points));
    setupObjectDuplication(app);
    assert(numel(findall(app.ObjectListBox.ContextMenu, 'Tag', 'WPDuplicateObject')) == 1);
    refreshObjectList(app, []);
    assert(strcmp(app.AblationSettingsPanel.Visible, 'off'));
    fprintf('Object duplication, independent edits, IDs, and list/menu checks passed\n');
end
