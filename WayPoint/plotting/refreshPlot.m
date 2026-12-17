function refreshPlot(hWP)
    % Rebuild scene graphics only. Stage polling never calls this function.
    if ~isprop(hWP,'SceneAxes') && ~isfield(hWP,'SceneAxes'), return; end
    axesList = [hWP.SceneAxes hWP.ZViewAxes];
    viewLimits=[hWP.SceneAxes.XLim hWP.SceneAxes.YLim];
    viewGuard=onCleanup(@()restoreXYView(hWP.SceneAxes,viewLimits));
    for ax = axesList
        delete(findall(ax,'Tag','WPSceneObject'));
        ax.NextPlot = 'add';
        axis(ax,'equal'); grid(ax,'on');
        xlabel(ax,'X (µm)');
    end
    title(axesList(1),'XY'); ylabel(axesList(1),'Y (µm)');
    title(axesList(2),'XZ projection'); ylabel(axesList(2),'Z (µm)');
    if isempty(hWP.hScene), return; end
    selected = selectedSceneObjectIndex(hWP);
    for i = 1:numel(hWP.hScene.hObjects)
        object = hWP.hScene.hObjects{i};
        color = [0.2 0.45 0.8];
        if isequal(i,selected), color = [0.9 0.4 0.1]; end
        for projection = 1:2
            ax = axesList(projection); dims = [1 projection+1];
            args = {'Tag','WPSceneObject','UserData',object.ID, ...
                'ButtonDownFcn',@(source,~)interact(hWP,i,projection,source)};
            if strcmp(object.Kind,'mesh')
                patch(ax,'Faces',object.Faces,'Vertices',object.Points(:,dims), ...
                    'FaceColor',color,'FaceAlpha',0.25,'EdgeColor','none',args{:});
            else
                p = object.Points;
                if strcmp(object.Kind,'polygon')
                    v = object.Polygon.Vertices;
                    p = [v repmat(object.ZRange(1),size(v,1),1)];
                    if projection == 2
                        p = boxPoints([min(v(:,1)) object.ZRange(1)], ...
                            [max(v(:,1)) object.ZRange(2)]);
                        p = [p(:,1) zeros(size(p,1),1) p(:,2)];
                    end
                elseif strcmp(object.Kind,'image')
                    p = boxPoints(object.XYZ(1:2)-object.FOV/2,object.XYZ(1:2)+object.FOV/2);
                    p(:,3) = object.XYZ(3);
                elseif strcmp(object.Kind,'circle')
                    t = linspace(0,2*pi,100)';
                    p = object.Points+[cos(t) sin(t) zeros(size(t))]*object.Diameter/2;
                    if projection == 2
                        b = boxPoints([min(p(:,1)) object.ZRange(1)], ...
                            [max(p(:,1)) object.ZRange(2)]);
                        p = [b(:,1) zeros(size(b,1),1) b(:,2)];
                    end
                end
                if isempty(p), continue; end
                style = '-'; if strcmp(object.Kind,'pointcloud'), style = '.'; end
                plot(ax,p(:,dims(1)),p(:,dims(2)),style,'Color',color,args{:});
            end
        end
    end
end

function p = boxPoints(lo,hi)
    p = [lo; hi(1) lo(2); hi; lo(1) hi(2); lo];
end

function interact(app,index,projection,source)
    refreshObjectList(app,index);
    if projection == 1
        beginSceneObjectDrag(app,source);
    else
        setSceneObjectZ(app);
    end
end

function restoreXYView(ax,limits)
    if isgraphics(ax)
        set(ax,'XLim',limits(1:2),'YLim',limits(3:4));
    end
end
