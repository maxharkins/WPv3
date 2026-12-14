classdef PowerSettingsTestApp < handle
    % Minimal app handle for settings and power display integration tests.
    properties
        UIFigure
        Config
        LaserPowerEditField
        ObjectivePowerValueLabel
    end
    methods
        function app=PowerSettingsTestApp()
            app.UIFigure=uifigure('Visible','off');
            app.LaserPowerEditField=uieditfield(app.UIFigure,'numeric','Value',50);
            app.ObjectivePowerValueLabel=uilabel(app.UIFigure);
            app.Config.Acquisition=struct('ObjectiveId','olympus-20x-095w', ...
                'Imaging',struct('Zoom',1.3),'Ablation',struct('Zoom',1.3), ...
                'Scanning',struct('StartZStack','Deep'));
        end
        function delete(app)
            if isgraphics(app.UIFigure), delete(app.UIFigure); end
        end
    end
end
