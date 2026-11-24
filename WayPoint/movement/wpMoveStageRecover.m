function [state,id]=wpMoveStageRecover(app,target,cancelled)
% Retry an absolute target only after fresh idle state; never replay exposure.
    client=wpGetStageClient(app);
    for attempt=1:3
        try
            client.waitForFresh(10,cancelled);waitIdle();
            id=movementRequest(app,'stage',target,true);
            state=client.waitForMove(id,35,cancelled);return;
        catch ME
            recoverable=startsWith(ME.identifier,'WPStage:') && ...
                ~any(strcmp(ME.identifier,{'WPStage:Cancelled','WPStage:Limit','WPStage:PositionChanged'}));
            if ~recoverable||cancelled()||attempt==3,rethrow(ME);end
            fprintf('[WP stage] Absolute positioning recovery %d/3: %s\n',attempt,ME.message);
            try client.stop();catch,end
        end
    end
    function waitIdle()
        deadline=tic;
        while true
            state=client.waitForFresh(10,cancelled);
            if ~state.moving&&isempty(state.active_id),client.assertReady();return;end
            if cancelled(),error('WPStage:Cancelled','Cancelled while waiting for idle stage.');end
            if toc(deadline)>10,error('WPStage:NotReady','Stage did not become idle during recovery.');end
            pause(.05);
        end
    end
end
