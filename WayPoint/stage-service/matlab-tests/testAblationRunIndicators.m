function testAblationRunIndicators()
    now=datetime(2026,12,7,1,0,0);
    s=wpAblationRunState([],'Preparing','',now);assert(isnat(s.StartedAt)&&isnat(s.EndedAt));
    s=wpAblationRunState(s,'Running','',now+seconds(5));assert(s.StartedAt==now+seconds(5));
    s=wpAblationRunState(s,'Paused','',now+seconds(8));
    s=wpAblationRunState(s,'Running','',now+seconds(12));assert(s.StartedAt==now+seconds(5));
    s=wpAblationRunState(s,'Completed','',now+seconds(20));assert(s.EndedAt==now+seconds(20));
    s=wpAblationRunState([],'Failed','Never began',now);assert(isnat(s.StartedAt)&&s.EndedAt==now);
    s=wpAblationRunState([],'Cancelled','Stopped',now);assert(isnat(s.StartedAt)&&s.EndedAt==now);
    win=wpOpenDesignWorkspace([]);cleanup=onCleanup(@()closeWindow(win)); %#ok<NASGU>
    scene=getappdata(win,'Scene');scene.addCircle([0 0],40,[0 0]);
    select=getappdata(win,'Select');select(1);
    slice=findobj(win,'Tag','DesignSlice');start=findobj(win,'Tag','DesignAblationStart');
    badge=findobj(win,'Tag','DesignRunState');times=findobj(win,'Tag','DesignRunTimes');
    slice.ButtonPushedFcn(slice,[]);assert(strcmp(badge.Text,'READY'));
    start.ButtonPushedFcn(start,[]);
    info=getappdata(win,'DesignRunInfo');assert(any(strcmp(info.State,{'Running','Completed'}))&&~isnat(info.StartedAt));
    if strcmp(info.State,'Running'),assert(isnat(info.EndedAt));end
    clock=tic;
    while ~strcmp(getappdata(win,'DesignRunInfo').State,'Completed')
        pause(.05);if toc(clock)>15,error('Test:Timeout','Simulation did not finish');end
    end
    info=getappdata(win,'DesignLastRun');assert(info.EndedAt>=info.StartedAt&&info.CompletedStrokes==info.TotalStrokes);
    assert(contains(badge.Text,'COMPLETED')&&contains(times.Text,'Ended:'));
    assert(findobj(win,'Tag','DesignRunProgressBar').Value==1);
    c=findobj(win,'Tag','DesignRunCounts');drawnow;
    fprintf('Counts bounds: %s | parent columns: %s | text: %s\n',mat2str(c.Position),strjoin(string(c.Parent.ColumnWidth),','),c.Value);
    exportapp(win,fullfile(pwd,'build','scan-completed-indicator.png'));
    % A subsequent cancelled run retains a distinct terminal result.
    scene.Objects{1}.ZRange=[0 100];scene.touch();select(1);slice.ButtonPushedFcn(slice,[]);
    start.ButtonPushedFcn(start,[]);start.ButtonPushedFcn(start,[]);assert(contains(badge.Text,'PAUSED'));
    start.ButtonPushedFcn(start,[]);assert(contains(badge.Text,'RUNNING'));
    cancel=findobj(win,'Type','uibutton','Text','Cancel');cancel.ButtonPushedFcn(cancel,[]);
    info=getappdata(win,'DesignLastRun');assert(strcmp(info.State,'Cancelled')&&~isnat(info.EndedAt));
    assert(contains(badge.Text,'CANCELLED')&&contains(times.Text,'Ended:'));
    fprintf('PASS: preparation has no false start time; actual playback timestamps, completed 100%%, persistent end state, pause/resume, cancellation and failure timestamps\n');
end
function closeWindow(win)
    if isgraphics(win),delete(win);end
end
