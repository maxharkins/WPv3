classdef Stage
    properties
        Size
        Position
        DisplayedPosition = [NaN NaN NaN]
    end
    
    properties
        Rectangle
        PlotStyle = {'Color', 'g', 'LineWidth', 4};
        Plot
    end

    methods
        function [obj] = Stage(app, Position)
            if nargin < 1
                return;
            elseif nargin < 2
                Position = [0 0 0];
            end
            obj.Position    = Position;
            obj.Size        = app.Settings.FOVSize_um;
            obj             = obj.UpdateStagePlot(app);
        end

        function [obj] = UpdateStagePlot(obj, app)
            if isempty(obj.Position) || isempty(obj.Size)
                return;
            end
            obj.Size        = [app.Settings.FOVSize_um, app.Settings.FOVSize_um];
            
            halfSize = obj.Size / 2;
            obj.Rectangle = [obj.Position(1:2) - halfSize, obj.Size(1:2)];

            xCorners = obj.Position(1) + [halfSize(1), -halfSize(1), -halfSize(1), halfSize(1), halfSize(1)];
            yCorners = obj.Position(2) + [halfSize(2), halfSize(2), -halfSize(2), -halfSize(2), halfSize(2)];
            zCorners = obj.Position(3) + zeros(1, 5);

            if isempty(obj.Plot) || ~isgraphics(obj.Plot)
                % Low-level line avoids plot3/newplot reinitializing axes or
                % their interaction toolbar during a telemetry update.
                obj.Plot = line(app.Axes_XYZ,'XData',xCorners,'YData',yCorners, ...
                    'ZData',zCorners,obj.PlotStyle{:});
            else
                set(obj.Plot,'XData',xCorners,'YData',yCorners,'ZData',zCorners);
            end
            obj.DisplayedPosition = obj.Position;
            if all(isfinite(obj.Position(1:2))), obj.Plot.Visible = 'on';
            else, obj.Plot.Visible = 'off'; end
        end

    end
end
