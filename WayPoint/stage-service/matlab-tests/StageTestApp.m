classdef StageTestApp < handle
    properties
        UIFigure
        Axes_XYZ
        Stage_Position_Edit_Field
        Settings = struct('FOVSize_um',100,'StageSettle_ms',100)
        hStage
        hMask = []
        aPath
        hSI
        isCancelled = false
        isPaused = false
    end
    methods
        function obj = StageTestApp()
            obj.UIFigure = uifigure('Visible','off');
            obj.Axes_XYZ = uiaxes(obj.UIFigure);
            hold(obj.Axes_XYZ,'on');
            obj.Stage_Position_Edit_Field = uieditfield(obj.UIFigure,'text');
            obj.hStage = Stage(obj,[NaN NaN 0]);
            obj.aPath = Path();
        end
        function delete(obj)
            if isgraphics(obj.UIFigure), delete(obj.UIFigure); end
        end
    end
end
