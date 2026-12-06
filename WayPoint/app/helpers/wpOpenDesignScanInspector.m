function win = wpOpenDesignScanInspector(design,selected)
% Inspect the same per-layer stroke lists used by the runner.
win = uifigure('Name','Design | Scan plan inspector','Position',[130 130 1030 640], ...
    'Tag','DesignScanInspector');
grid = uigridlayout(win,[4 4]);
grid.RowHeight = {30,28,26,'1x'};
grid.ColumnWidth = {'1x','1x','1x',300};
object = uidropdown(grid,'Items',{'No prepared objects'},'Tag','DesignInspectObject','ValueChangedFcn',@selectObject);
tile = uidropdown(grid,'Items',{'No tiles'},'Tag','DesignInspectTile','ValueChangedFcn',@selectTile);
layer = uidropdown(grid,'Items',{'No Z layers'},'Tag','DesignInspectZ','ValueChangedFcn',@drawLayer);
uibutton(grid,'Text','Refresh','ButtonPushedFcn',@(~,~)reload());
status = uilabel(grid); status.Layout.Row = 2; status.Layout.Column = [1 4];
location = uilabel(grid); location.Layout.Row = 3; location.Layout.Column = [1 4];
ax = uiaxes(grid); ax.Layout.Row = 4; ax.Layout.Column = [1 3];
config = uitextarea(grid,'Editable','off','Tag','DesignInspectConfig');
config.Layout.Row = 4; config.Layout.Column = 4;
queue = [];
reload();

    function reload()
        queue = design.hScanPlan;
        if isempty(queue)
            set(object,'ItemsData',[],'Items',{'No prepared objects'},'Enable','off');
            set(tile,'ItemsData',[],'Items',{'No tiles'},'Enable','off');
            set(layer,'ItemsData',[],'Items',{'No Z layers'},'Enable','off');
            status.Text = 'Click Slice in Design, then Refresh.';
            location.Text = '';
            config.Value = {''};
            cla(ax,'reset');
            return;
        end
        names = cellfun(@(part)part.DesignObject.Name,queue.Objects,'UniformOutput',false);
        items = compose('%d. %s',(1:numel(names)).',string(names(:)));
        set(object,'Items',cellstr(items),'ItemsData',1:numel(names), ...
            'Value',max(1,min(selected,numel(names))),'Enable','on');
        selectObject();
    end

    function selectObject(~,~)
        selected = object.Value;
        part = queue.Objects{selected};
        count = numel(part.Tiles);
        set(tile,'Items',cellstr(compose('Tile %d',1:count)),'ItemsData',1:count, ...
            'Value',1,'Enable','on');
        selectTile();
    end

    function selectTile(~,~)
        part = queue.Objects{object.Value};
        zs = part.Tiles(tile.Value).Z;
        set(layer,'Items',cellstr(compose('%d. Z %.4g µm',(1:numel(zs)).',zs(:))), ...
            'ItemsData',1:numel(zs),'Value',1,'Enable','on');
        drawLayer();
    end

    function drawLayer(~,~)
        part = queue.Objects{object.Value};
        currentTile = part.Tiles(tile.Value);
        contour = isfield(part,'BlankBetweenSegments') && part.BlankBetweenSegments;
        paths = wpChannelLayerPaths(currentTile,layer.Value,contour);
        isCurrent = design.PlanIsCurrent && isequaln(queue,design.hScanPlan);
        if isCurrent
            status.Text = ['Prepared plan · ' design.RunStatus{object.Value}];
        else
            status.Text = 'Older plan · refresh or re-slice in Design';
        end
        location.Text = sprintf('Stage XY (%.3f, %.3f) µm   |   Z %.3f µm   |   %d strokes', ...
            currentTile.XY,currentTile.Z(layer.Value),numel(paths));
        cfg = part.Config;
        config.Value = cellstr(splitlines(sprintf(['%s\n\nScan speed: %.6g mm/s\nEquivalent PDT at 500 nm: %.6g ms\nPower: %.6g %%\n' ...
            'Requested XY resolution: %.6g µm\nRequested Z interval: %.6g µm\n' ...
            'Tile overlap: %.6g µm\nFOV: %.6g µm\nZoom: %.6g\n' ...
            'Beam waist: %.6g µm\nBeam overlap: %.6g %%'],part.Description, ...
            cfg.ScanSpeed_mm_s,.5/cfg.ScanSpeed_mm_s,cfg.Power_pct,cfg.XYResolution_um,cfg.ZStep_um, ...
            cfg.TileOverlap_um,cfg.FOV_um,cfg.Zoom,cfg.BeamWaist_um,cfg.BeamOverlap*100)));
        cla(ax,'reset');
        hold(ax,'on');
        d = cfg.FOV_um/2;
        rectangle(ax,'Position',[-d -d 2*d 2*d],'EdgeColor',[.5 .5 .5]);
        pieces = cellfun(@(xy)[xy;NaN NaN],paths,'UniformOutput',false);
        points = vertcat(pieces{:});
        if ~isempty(points)
            plot(ax,points(:,1),points(:,2),'Color',[0 .43 .7]);
            starts = cell2mat(cellfun(@(xy)xy(1,:),paths(:),'UniformOutput',false));
            ends = cell2mat(cellfun(@(xy)xy(end,:),paths(:),'UniformOutput',false));
            scatter(ax,starts(:,1),starts(:,2),18,[0 .55 .3],'filled');
            scatter(ax,ends(:,1),ends(:,2),20,[.8 .3 .12],'x');
        end
        axis(ax,'equal');
        xlim(ax,[-d d]*1.05); ylim(ax,[-d d]*1.05);
        title(ax,'Tile-local strokes · green start · orange end');
        xlabel(ax,'X (µm)'); ylabel(ax,'Y (µm)');
    end
end
