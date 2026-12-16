function beginSceneObjectDrag(app, source, readPoint)
% Preview XY motion using existing graphics; commit geometry once on release.
    fig = app.UIFigure;
    if ~strcmp(fig.SelectionType,'normal'), return; end
    if isappdata(fig,'WPScanRunning') && getappdata(fig,'WPScanRunning'), return; end
    ax = app.SceneAxes;
    if nargin<3, readPoint=@()ax.CurrentPoint(1,1:2); end
    start = readPoint();
    id = source.UserData;
    oldMotion = fig.WindowButtonMotionFcn;
    oldUp = fig.WindowButtonUpFcn;
    oldXMode = ax.XLimMode; oldYMode = ax.YLimMode;
    ax.XLimMode = 'manual'; ax.YLimMode = 'manual';
    graphics = findall(ax,'Tag','WPSceneObject');
    graphics = graphics(arrayfun(@(h)isequal(h.UserData,id),graphics));
    original = cell(size(graphics));
    for k=1:numel(graphics)
        if isprop(graphics(k),'Vertices'), original{k}=graphics(k).Vertices;
        else, original{k}=[graphics(k).XData(:) graphics(k).YData(:)]; end
    end
    delta = [0 0];
    fig.WindowButtonMotionFcn = @motion;
    fig.WindowButtonUpFcn = @finish;
    function motion(~,~)
        point = readPoint();
        if ~all(isfinite(point)), return; end
        delta = point-start;
        for n=1:numel(graphics)
            if ~isgraphics(graphics(n)), continue; end
            p = original{n}+delta;
            if isprop(graphics(n),'Vertices'), graphics(n).Vertices=p;
            else, graphics(n).XData=p(:,1); graphics(n).YData=p(:,2); end
        end
    end
    function finish(~,~)
        fig.WindowButtonMotionFcn = oldMotion;
        fig.WindowButtonUpFcn = oldUp;
        ax.XLimMode = oldXMode; ax.YLimMode = oldYMode;
        index = app.hScene.objectIndex(id);
        if ~isempty(index)
            refreshObjectList(app,index);
            translateSceneObject(app,[delta 0]);
        end
        refreshPlot(app);
    end
end
