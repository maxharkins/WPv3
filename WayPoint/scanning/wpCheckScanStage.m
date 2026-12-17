function wpCheckScanStage(app,target,frame)
% Boundary verification before exposure; not a per-sample-age playback gate.
    if ~isvalid(app) || ~isgraphics(app.UIFigure), error('WPStage:Cancelled','WayPoint closed.'); end
    stage=wpRequireStage(app); stage.service();
    if app.isCancelled, error('WPStage:Cancelled','Scan cancelled.'); end
    if stage.ControlGeneration~=frame.ControlGeneration
        error('WPStage:OwnershipChanged','XY control reconnected during the scan. The run was stopped.');
    end
    if ~strcmp(stage.SessionID,frame.SessionID) || ...
            ~strcmp(stage.CoordinateReferenceID,frame.ReferenceID) || ...
            ~isequal(stage.ZeroOffset,frame.ZeroOffset)
        error('WPStage:ReferenceChanged','XY session or coordinate origin changed during scanning.');
    end
    if stage.SettingsRevision~=frame.SettingsRevision
        error('WPStage:ConfigurationChanged','XY settings changed during scanning.');
    end
    % Arrival was accepted by wpWaitForStageMove. Idle feedback jitter may
    % toggle Settled afterward; do not require a second settling cycle.
    if ~stage.PositionValid || ~isempty(stage.ActiveMoveID) || ~isempty(stage.ActiveFaults)
        stage.assertReady();
    end
    tolerance=1; % XY encoder reports whole microns; acceptance is per axis.
    delta=stage.Position-target;
    if any(abs(delta)>tolerance)
        error('WPStage:MovedDuringScan', ...
            'XY position check failed at wpCheckScanStage (position check, no timeout): offset [%g, %g] um; tolerance %g um.', ...
            delta(1),delta(2),tolerance);
    end
end
