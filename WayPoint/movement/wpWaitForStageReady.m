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
        if strcmp(stage.ConnectionState,'Faulted') || ~isempty(stage.ActiveFaults) || toc(started)>timeout_s
            stage.assertReady();
        end
        pause(.01);
    end
end
