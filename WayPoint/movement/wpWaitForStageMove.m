function result=wpWaitForStageMove(app,id,requireCurrentSettling)
% Acquisition waits for this command's verified outcome, servicing the UI/lease.
    if nargin<3, requireCurrentSettling=true; end
    stage=wpRequireStage(app);
    timeout=stage.Settings.MoveTimeout_s+stage.Settings.StopTimeout_s+2;
    started=tic; stopStarted=[];
    while true
        checkUI(app);
        if ~isvalid(stage) || app.Stage~=stage
            error('WPStage:ReferenceChanged','The XY client changed during a move.');
        end
        try
            stage.service(); drawnow;
        catch err
            checkUI(app);
            rethrow(err);
        end
        checkUI(app);
        if app.isCancelled && isempty(stopStarted)
            stage.stop(); stopStarted=tic;
        end
        result=stage.getResult(id);
        if ~isempty(result), break; end
        if ~isempty(stopStarted) && toc(stopStarted)>stage.Settings.StopTimeout_s+2
            error('WPStage:Cancelled','XY cancellation stop wait failed at wpWaitForStageMove: elapsed %.3f s > timeout %.3f s; stop outcome unknown.',toc(stopStarted),stage.Settings.StopTimeout_s+2);
        end
        if toc(started)>timeout
            elapsed=toc(started);
            stage.stop();
            error('WPStage:WaitTimedOut','XY result wait failed at wpWaitForStageMove: elapsed %.3f s > timeout %.3f s; outcome unknown; stop requested.',elapsed,timeout);
        end
        pause(0.01);
    end
    if ~isempty(stopStarted) || app.isCancelled, error('WPStage:Cancelled','Scan cancelled during XY motion.'); end
    if ~strcmp(result.Status,'Succeeded')
        if ~isfield(result,'Message'), result.Message='Worker provided no failure detail; restart the updated worker.'; end
        error('WPStage:MoveFailed','XY command result check failed at wpWaitForStageMove: status=%s, code=%s. %s',result.Status,result.Code,result.Message);
    end
    if ~isfield(result,'CompletionQuality') || ~strcmp(result.CompletionQuality,'Verified')
        error('WPStage:UnverifiedMove','XY completion-quality check failed at wpWaitForStageMove: required Verified (state check, no timeout).');
    end
    if ~requireCurrentSettling, return; end % The command result already includes worker-verified settling.
    wpWaitForStageReady(app);
    if ~stage.IsSettled, error('WPStage:NotSettled','XY settling check failed at wpWaitForStageMove: IsSettled=0, required 1; motion=%s (state check, no timeout).',stage.MotionState); end
end
function checkUI(app)
    if ~isvalid(app) || ~isgraphics(app.UIFigure)
        error('WPStage:Cancelled','WayPoint closed during XY motion.');
    end
end
