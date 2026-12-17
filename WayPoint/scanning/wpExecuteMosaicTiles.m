function run=wpExecuteMosaicTiles(app,plan,io)
% Move XY once, then let ScanImage execute its entire existing GRAB/stack.
    stage=wpRequireStage(app);
    app.isCancelled=false; app.isPaused=false;
    wpWaitForStageReady(app); frame=wpStageFrame(stage);
    openLoop=isfield(plan.Execution.Scanning,'OpenLoopMotion') && plan.Execution.Scanning.OpenLoopMotion;
    setappdata(app.UIFigure,'WPScanRunning',true);
    guard=onCleanup(@()unlock(app));
    run=struct('Status','running','TilesCompleted',0,'XYResults',{{}}, ...
        'OpenLoopMotion',openLoop,'StartedAt',datetime('now'),'Error','');
    target=[];
    try
        for t=1:numel(plan.Tiles)
            service(); target=plan.Tiles(t).XY+frame.ZeroOffset;
            if openLoop
                id=stage.moveToAssumed(target,frame.ControlGeneration);
            else
                wpWaitForStageReady(app);
                id=stage.moveTo(target,frame.ControlGeneration);
                run.XYResults{end+1}=wpWaitForStageMove(app,id,false);
            end
            beforeCapture();
            io.Capture(t,@service,@beforeCapture);
            run.TilesCompleted=t;
            app.ScanStatusLabel.Text=sprintf('Mosaic: saved tile %d/%d',t,numel(plan.Tiles));
        end
        run.Status='completed';
    catch err
        try, stage.stop(); stage.service(); catch, end
        run.Error=err.message;
        if strcmp(err.identifier,'WPStage:Cancelled')
            run.Status='cancelled';
        else
            rethrow(err);
        end
    end
    function service()
        if ~isvalid(app) || ~isgraphics(app.UIFigure), error('WPStage:Cancelled','WayPoint closed.'); end
        stage.service(); drawnow;
        if ~isvalid(app) || ~isgraphics(app.UIFigure) || app.isCancelled
            error('WPStage:Cancelled','Mosaic cancelled.');
        end
        if ~isequaln(wpStageFrame(stage),frame), error('WPStage:ReferenceChanged','XY ownership, reference or settings changed.'); end
        if ~isempty(stage.ActiveFaults), stage.assertReady(); end
        if openLoop && exist('id','var')
            result=stage.getResult(id);
            if ~isempty(result) && ~strcmp(result.Status,'Succeeded')
                error('WPStage:MoveFailed','XY command failed: %s / %s',result.Status,result.Code);
            end
        end
    end
    function beforeCapture()
        service();
        if ~openLoop, wpCheckScanStage(app,target,frame); end
    end
end
function unlock(app)
    if isvalid(app) && isgraphics(app.UIFigure)
        setappdata(app.UIFigure,'WPScanRunning',false);
    end
end
