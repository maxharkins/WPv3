function app = makeObjectControlsTestApp(scene)
% Lightweight real UI components for hardware-independent callback tests.
    app.UIFigure = uifigure('Visible', 'off');
    parent = uigridlayout(app.UIFigure, [1 2]);
    app.ObjectsGridLayout = uigridlayout(parent, [1 1]);
    app.ObjectListBox = uilistbox(app.ObjectsGridLayout);
    app.ObjectListBox.Layout.Row = 1;
    app.ObjectListBox.Layout.Column = 1;
    app.AblationSettingsPanel = uipanel(parent);
    app.SelectedObjectNameLabel = uilabel(app.AblationSettingsPanel);
    app.LaserExposureGridLayout = uigridlayout(app.AblationSettingsPanel, [4 2]);
    fields = objectScanSettingFields();
    for i = 1:size(fields,1)
        app.(fields{i,2}) = uieditfield(app.LaserExposureGridLayout, 'numeric');
    end
    app.DwellTimeLabel = uilabel(app.LaserExposureGridLayout);
    app.DwellTimeValueLabel = uilabel(app.LaserExposureGridLayout);
    app.ObjectivePowerLabel = uilabel(app.LaserExposureGridLayout);
    app.ObjectivePowerValueLabel = uilabel(app.LaserExposureGridLayout);
    app.hScene = scene;
end
