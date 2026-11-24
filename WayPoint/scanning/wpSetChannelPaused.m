function wpSetChannelPaused(app,paused)
    app.isPaused=logical(paused);
    label='Pause';if paused,label='Resume';end
    if isprop(app,'Pause_Button')&&isgraphics(app.Pause_Button),app.Pause_Button.Text=label;end
    win=getappdata(app.UIFigure,'WPChannelPlanner');
    if ~isempty(win)&&isgraphics(win)
        button=findall(win,'Tag','WPChannelPause');
        if ~isempty(button),button.Text=label;end
    end
end
