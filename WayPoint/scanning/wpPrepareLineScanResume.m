function wpPrepareLineScanResume(app,checkpoint,plan)
% User-requested recovery: beam off, stop/refresh XY, then normal scan code
% repositions to the pending tile and verifies zeroed sample Z.
    checkpoint.validate(plan);
    if ~checkpoint.canResume(),error('WPScan:ResumeBlocked','%s',checkpoint.ErrorMessage);end
    app.hSI.hScan2D.hBeams{1}.setPowerFraction(0);
    client=wpGetStageClient(app);client.stop();started=tic;
    while true
        client.waitForFresh(10,@()app.isCancelled);
        if isequal(client.Latest.moving,false)
            try
                client.assertReady();break;
            catch err
                if ~strcmp(err.identifier,'WPStage:NotReady'),rethrow(err);end
            end
        end
        if toc(started)>10,error('WPStage:NotReady','Stage did not stop; resume refused.');end
        pause(.05);
    end
    checkpoint.validate(wpLineScanPlanSnapshot(app)); % Includes fresh controller session/units.
end
