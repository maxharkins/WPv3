function wpWaitForStageReady(app,timeout_s)
% Refresh feedback at motion/exposure boundaries without reconnecting it.
    if nargin<2, timeout_s=5; end
    stage=wpRequireStage(app); started=tic;
    while true
        if ~isvalid(app) || ~isgraphics(app.UIFigure) || app.isCancelled
            error('WPStage:Cancelled','WayPoint scan cancelled.');
        end
        stage.service(); drawnow;
        if ~isvalid(stage) || app.Stage~=stage
            error('WPStage:ReferenceChanged','The XY client changed while waiting for feedback.');
        end
        if stage.IsReady, return; end
        if toc(started)>timeout_s
            error('WPStage:ReadyTimeout','XY readiness wait failed at wpWaitForStageReady: elapsed %.3f s > timeout %.3f s. %s',toc(started),timeout_s,stage.failedChecks());
        end
        if strcmp(stage.ConnectionState,'Faulted') || ~isempty(stage.ActiveFaults)
            stage.assertReady();
        end
        pause(.01);
    end
end
