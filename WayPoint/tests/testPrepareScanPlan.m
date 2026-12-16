function testPrepareScanPlan()
% Exercise UI plan preparation independently of native geometry compilation.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    app=StageIntegrationTestApp(); cleanup=onCleanup(@()delete(app));
    source=WPScene.createObject('polygon','layered','Polygon', ...
        polyshape([0 1 1 0],[0 0 1 1]),'ZRange',[1 3]);
    app.hScene=WPScene(source);
    setappdata(app.ObjectListBox,'WPSelectedObjectID',source.ID);
    app.Config=struct('ObjectiveId','olympus-20x-095w','Scanning',struct('StartZStack','Deep'));
    wpPrepareScanPlan(app,@template);
    plan=app.hScanPlan; tile=plan.Tiles;
    assert(isequal(tile.Z,[1 2 3]));
    fields={'PathsXY_um','PathInfo','RectangleOrders','Rectangles','RectanglesCenterWH_um'};
    for k=1:numel(fields), assert(numel(tile.(fields{k}))==3); end
    assert(~plan.IsExtrusionTemplate && wpScanPlanMatchesSelection(app));
    assert(isequal(plan.Execution.Object,source));
    assert(isequal(tile.PathInfo{3}.LaserOn,[true;false]));
    assert(isempty(app.Stage)); % planning performs no hardware access
    fprintf('testPrepareScanPlan passed\n');
end
function plan=template(~,~)
    tile=struct('XY',[0 0],'Z',0,'PathsXY_um',{{[0 0;1 0;2 0]}}, ...
        'PathInfo',{{struct('LaserOn',[true;false])}},'RectangleOrders',{{1}}, ...
        'Rectangles',{{[0 0 1 1]}},'RectanglesCenterWH_um',{{[0 0 1 1]}});
    plan=struct('Tiles',tile,'IsExtrusionTemplate',true);
end
