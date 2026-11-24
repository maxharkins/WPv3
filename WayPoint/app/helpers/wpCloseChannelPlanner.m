function wpCloseChannelPlanner(win,~)
% Named close callback survives reloading the planner's implementation.
    if ~isgraphics(win),return;end
    if isequal(getappdata(win,'WPChannelRunning'),true)
        setappdata(win,'WPChannelCancelRequested',true);
        setappdata(win,'WPChannelCloseRequested',true);
        win.Name='Channel workflow: cancelling before close...';
    else
        delete(win);
    end
end
