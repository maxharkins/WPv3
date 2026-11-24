function wpUpdateChannelMosaicPreview(app,capture,phase)
% Stage-positioned first-channel maximum projection; raw files remain intact.
    try
        wpDesignAcceptCapture(app,capture,phase);
    catch ME
        warning('WPDesign:Mosaic','Design layer update: %s',ME.message);
    end
    window=getappdata(app.UIFigure,'WPChannelMosaicPreview');
    runId=capture.metadata.channel_run_id;
    if isempty(window)||~isgraphics(window)
        window=uifigure('Name','Channel before / after mosaics','Position',[220 150 1100 600]);
        layout=uigridlayout(window,[1 2]);
        state=struct('before',uiaxes(layout),'after',uiaxes(layout),'images',containers.Map(),'runId',runId);
        hold(state.before,'on');hold(state.after,'on');
        title(state.before,'BEFORE · first-channel max projection');title(state.after,'AFTER · first-channel max projection');
        menu=uicontextmenu(window);
        uimenu(menu,'Text','Clear image overlays','MenuSelectedFcn',{@wpClearChannelMosaicPreview,window});
        state.before.ContextMenu=menu;state.after.ContextMenu=menu;
        setappdata(window,'State',state);setappdata(app.UIFigure,'WPChannelMosaicPreview',window);
    end
    state=getappdata(window,'State');
    if ~strcmp(state.runId,runId)
        cla(state.before);cla(state.after);state.images=containers.Map();state.runId=runId;
    end
    ax=state.(phase);metadata=capture.metadata;
    if isfield(capture,'pageIndex')&&~isempty(capture.pageIndex)
        pages=capture.pageIndex;[~,keep]=unique(pages(:,3),'stable');pages=pages(keep,:);data=[];
        for k=1:size(pages,1)
            plane=imread(capture.files{pages(k,5)},pages(k,4));
            if isempty(data),data=plane;else,data=max(data,plane);end
        end
    else,data=imread(capture.files{1},1);end
    key=sprintf('%s-%d',phase,metadata.tile_index);
    if isKey(state.images,key)&&isgraphics(state.images(key))
        h=state.images(key);h.CData=max(h.CData,data);
    else
        fov=metadata.fov_um;xy=metadata.xyz_um(1:2);
        h=image(ax,'XData',xy(1)+[-1 1]*fov(1)/2,'YData',xy(2)+[-1 1]*fov(2)/2, ...
            'CData',data,'CDataMapping','scaled');state.images(key)=h;
    end
    set(ax,'YDir','normal');axis(ax,'image');colormap(ax,gray);xlabel(ax,'Stage X (um)');ylabel(ax,'Stage Y (um)');
    setappdata(window,'State',state);
end
