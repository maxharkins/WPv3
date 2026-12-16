function translateSceneObject(app, delta)
% Translate the actual scan geometry so preview and execution agree.
    if isappdata(app.UIFigure,'WPScanRunning') && getappdata(app.UIFigure,'WPScanRunning')
        error('WPScene:ScanRunning','Wait for the scan to finish before moving objects.');
    end
    index = selectedSceneObjectIndex(app);
    if isempty(index), return; end
    if nargin < 2
        answer = inputdlg({'ΔX (µm)','ΔY (µm)','ΔZ (µm)'}, ...
            'Move selected object',1,{'0','0','0'});
        if isempty(answer), return; end
        delta = str2double(answer)';
    end
    validateattributes(delta,{'numeric'},{'real','finite','numel',3});
    delta = reshape(delta,1,3);
    if all(delta == 0), return; end
    object = app.hScene.hObjects{index};
    if ~isempty(object.Points), object.Points = object.Points+delta; end
    if ~isempty(object.Polygon.Vertices)
        object.Polygon = translate(object.Polygon,delta(1:2));
    end
    if ~isempty(object.ZRange), object.ZRange = object.ZRange+delta(3); end
    if isfield(object,'XYZ'), object.XYZ = object.XYZ+delta; end
    if isfield(object,'Paths')
        object.Paths = cellfun(@(p)p+delta,object.Paths,'UniformOutput',false);
    end
    app.hScene.hObjects{index} = object;
    app.hScene.clearObjectSlices(index);
    if isprop(app,'hScanPlan') || isfield(app,'hScanPlan')
        app.hScanPlan = [];
    end
    refreshZSliceSelectionUI(app);
    refreshPlot(app);
end
