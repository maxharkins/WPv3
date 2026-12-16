classdef StageIntegrationTestApp < handle
    properties
        Stage
        hSI=[]
        hSICtl=[]
        hScene=[]
        hScanPlan=[]
        Config=struct()
        isCancelled=false
        isPaused=false
        UIFigure
        ObjectListBox
        ScanStatusLabel
        CurrentScanLayerAxes=[]
    end
    methods
        function obj=StageIntegrationTestApp()
            obj.UIFigure=uifigure('Visible','off');
            obj.ScanStatusLabel=uilabel(obj.UIFigure);
            obj.ObjectListBox=uilistbox(obj.UIFigure,'Items',{});
        end
        function delete(obj)
            if ~isempty(obj.Stage) && isvalid(obj.Stage), delete(obj.Stage); end
            if isgraphics(obj.UIFigure), delete(obj.UIFigure); end
        end
    end
end
