function wpAssertManualMotionAllowed(app)
% Enforce the scan lock at execution time, including already-queued callbacks.
    if isappdata(app.UIFigure,'WPScanRunning') && getappdata(app.UIFigure,'WPScanRunning') && ...
            ~(app.isPaused && isequal(getappdata(app.UIFigure,'WPScanMotionPaused'),true))
        error('WPStage:ScanRunning','Manual motion and stage settings are locked during scanning.');
    end
end
