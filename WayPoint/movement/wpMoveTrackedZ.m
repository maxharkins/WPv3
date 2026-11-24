function z=wpMoveTrackedZ(app,target)
% Move and verify in ScanImage's zeroed sample frame; never use axes Z.
    validateattributes(target,{'numeric'},{'scalar','real','finite'});
    previous=wpGetTrackedZ(app);
    if abs(target-previous)<=1e-9,z=previous;return;end
    try
        % ScanImage's second argument is ASYNC, not blocking.
        app.hSI.hMotors.moveSample([NaN NaN target],false);
        % Controller completion and fresh position reporting can lag the call.
        % Wait for confirmed target arrival; never replay the move or exposure.
        started=tic;
        while true
            z=wpGetTrackedZ(app);
            if abs(z-target)<=0.1,break;end
            if toc(started)>=5
                error('WPStage:ZReadback','Zeroed sample Z readback %g did not reach target %g um within 5 seconds after move (tolerance 0.1 um).',z,target);
            end
            pause(.05);
        end
    catch ME
        app.hStage.Position(3)=NaN; % Outcome uncertain; never retain a false Z.
        rethrow(ME);
    end
end
