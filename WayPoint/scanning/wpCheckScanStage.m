function wpCheckScanStage(app,target,frame)
% Called before/during playback. Loss or external motion aborts beam playback.
    if ~isvalid(app) || ~isgraphics(app.UIFigure), error('WPStage:Cancelled','WayPoint closed.'); end
    stage=wpRequireStage(app); stage.service();
    if app.isCancelled, error('WPStage:Cancelled','Scan cancelled.'); end
    if ~strcmp(stage.SessionID,frame.SessionID) || ...
            ~strcmp(stage.CoordinateReferenceID,frame.ReferenceID) || ...
            ~isequal(stage.ZeroOffset,frame.ZeroOffset)
        error('WPStage:ReferenceChanged','XY session or coordinate origin changed during scanning.');
    end
    if stage.SettingsRevision~=frame.SettingsRevision
        error('WPStage:ConfigurationChanged','XY settings changed during scanning.');
    end
    stage.assertReady();
    if ~stage.IsSettled || any(abs(stage.Position-target)>stage.Settings.PositionTolerance_um)
        error('WPStage:MovedDuringScan','XY is not settled at the accepted tile position.');
    end
end
