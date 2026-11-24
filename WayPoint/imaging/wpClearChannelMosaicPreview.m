function wpClearChannelMosaicPreview(~,~,window)
% Preview only: never removes saved images or acquisition metadata.
    if ~isgraphics(window),return;end
    state=getappdata(window,'State');cla(state.before);cla(state.after);
    state.images=containers.Map();setappdata(window,'State',state);
end
