function result=wpWaitForStageMove(app,id)
% Acquisition waits for this command's verified outcome, servicing the UI/lease.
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
            error('WPStage:Cancelled','Scan cancelled; XY stop outcome is unknown.');
        end
        if toc(started)>timeout
            stage.stop();
            error('WPStage:WaitTimedOut','XY move outcome is unknown; stop requested. Scan aborted.');
        end
        pause(0.01);
    end
    if ~isempty(stopStarted) || app.isCancelled, error('WPStage:Cancelled','Scan cancelled during XY motion.'); end
    if ~strcmp(result.Status,'Succeeded')
        error('WPStage:MoveFailed','XY move %s: %s.',result.Status,result.Code);
    end
    if ~isfield(result,'CompletionQuality') || ~strcmp(result.CompletionQuality,'Verified')
        error('WPStage:UnverifiedMove','Acquisition requires verified XY completion.');
    end
    wpWaitForStageReady(app);
    if ~stage.IsSettled, error('WPStage:NotSettled','XY settling is not verified.'); end
end
function checkUI(app)
    if ~isvalid(app) || ~isgraphics(app.UIFigure)
        error('WPStage:Cancelled','WayPoint closed during XY motion.');
    end
end
