function fig = showScanPlan(plan, options)
%SHOWSCANPLAN Preview sliceObject rasters and highlight long connectors.
% showScanPlan(plan) uses each layer's PathInfo.JumpThreshold_um (by default
% 10*HatchSpacing_um). JumpThreshold_um overrides it across all tiles/layers.
% Edit the threshold in the preview without rebuilding paths. Only rectangle
% connectors strictly longer than the threshold are highlighted. Coordinates
% are tile-local microns; laser state and planned paths are unchanged.
    arguments
        plan (1,1) struct
        options.JumpThreshold_um = []
        options.Visible (1,1) string {mustBeMember(options.Visible,["on","off"])} = "on"
    end
    override=options.JumpThreshold_um;
    if ~isempty(override)
        validateattributes(override,{'numeric'},{'scalar','real','finite','nonnegative'});
    end
    if ~isfield(plan,'Tiles') || isempty(plan.Tiles)
        error('WPPreview:EmptyPlan','The plan has no occupied tiles to preview.');
    end
    if ~all(isfield(plan.Tiles,{'PathsXY_um','PathInfo'}))
        error('WPPreview:PathInfo','Use a raster plan returned by sliceObject.');
    end
    fig=uifigure('Name','Scanpath preview','Position',[100 100 820 600], ...
        'Visible',options.Visible);
    layout=uigridlayout(fig,[3 1]);
    layout.RowHeight={36,36,'1x'};
    selectors=uigridlayout(layout,[1 4]);
    selectors.Layout.Row=1;selectors.ColumnWidth={35,'1x',45,'1x'};selectors.Padding=[0 0 0 0];
    uilabel(selectors,'Text','Tile');
    tileSelect=uidropdown(selectors,'Items',cellstr(string(1:numel(plan.Tiles))), ...
        'Tag','WPPreviewTile','ValueChangedFcn',@changeTile);
    uilabel(selectors,'Text','Layer');
    layerSelect=uidropdown(selectors,'Items',{'1'},'Tag','WPPreviewLayer', ...
        'ValueChangedFcn',@(~,~)redraw());
    controls=uigridlayout(layout,[1 4]);
    controls.Layout.Row=2;controls.ColumnWidth={180,100,145,'1x'};controls.Padding=[0 0 0 0];
    uilabel(controls,'Text','Highlight connectors > (µm)');
    thresholdField=uieditfield(controls,'numeric','Limits',[0 Inf], ...
        'Tag','WPJumpThreshold','ValueChangedFcn',@changeThreshold);
    usePlan=uicheckbox(controls,'Text','Use plan threshold','Value',isempty(override), ...
        'Tag','WPUsePlanThreshold','ValueChangedFcn',@changeMode);
    status=uilabel(controls,'Text','','Tag','WPJumpCount');
    ax=uiaxes(layout);ax.Layout.Row=3;
    changeTile([],[]);

    function changeTile(~,~)
        tile=plan.Tiles(str2double(tileSelect.Value));
        layerSelect.Items=cellstr(string(1:numel(tile.Z)));
        layerSelect.Value=layerSelect.Items{1};
        redraw();
    end

    function changeThreshold(~,~)
        override=thresholdField.Value;
        usePlan.Value=false;
        redraw();
    end

    function changeMode(~,~)
        if usePlan.Value,override=[];else,override=thresholdField.Value;end
        redraw();
    end

    function redraw()
        t=str2double(tileSelect.Value);k=str2double(layerSelect.Value);
        tile=plan.Tiles(t);xy=tile.PathsXY_um{k};info=tile.PathInfo{k};
        threshold=override;
        if isempty(threshold),threshold=info.JumpThreshold_um;end
        thresholdField.Value=threshold;
        large=info.ConnectorLengths_um>threshold;
        segments=info.ConnectorSegmentIndices(large);
        lengths=info.ConnectorLengths_um(large);
        cla(ax);hold(ax,'on');
        plot(ax,xy(:,1),xy(:,2),'-','Color',[0 .447 .741], ...
            'DisplayName','Raster / short connector','Tag','WPRasterPath');
        % NaN-separated pairs preserve actual segment endpoints and avoid
        % connecting unrelated jumps. Never decimate this overlay.
        x=[xy(segments,1),xy(segments+1,1),nan(numel(segments),1)]';
        y=[xy(segments,2),xy(segments+1,2),nan(numel(segments),1)]';
        if isempty(segments),x=nan;y=nan;end
        plot(ax,x(:),y(:),'--','Color',[.85 .325 .098],'LineWidth',2, ...
            'DisplayName','Long connector','Tag','WPLongConnectors');
        mid=(xy(segments,:)+xy(segments+1,:))/2;
        if ~isempty(segments)
            text(ax,mid(:,1),mid(:,2),compose(' %.3g µm',lengths), ...
                'VerticalAlignment','bottom','Interpreter','none');
        end
        hold(ax,'off');axis(ax,'equal');grid(ax,'on');
        xlabel(ax,'X (µm, tile-local)');ylabel(ax,'Y (µm, tile-local)');
        title(ax,sprintf('Tile %d · Z = %.3g µm',t,tile.Z(k)));
        legend(ax,'Location','best');
        status.Text=sprintf('%d / %d highlighted',sum(large),numel(large));
    end
end
