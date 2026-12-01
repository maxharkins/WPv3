classdef LineScanTestApp < StageTestApp
    properties
        hStacks
        hSICtl=struct()
        Arbitrary_Line_Scan_Grid
    end
    methods
        function obj=LineScanTestApp()
            obj.Arbitrary_Line_Scan_Grid=uigridlayout(obj.UIFigure,[5 2]);
        end
    end
end
