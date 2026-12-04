function [z,timing]=wpMoveTrackedZ(app,target,async)
% Move and verify in ScanImage's zeroed sample frame; never use axes Z.
    if nargin<3,async=false;end
    validateattributes(target,{'numeric'},{'scalar','real','finite'});
    phase=tic;
    previous=wpGetTrackedZ(app);
    timing=struct('initialReadback_s',toc(phase),'dispatch_s',0,'completion_s',0,'finalReadback_s',0);
    if abs(target-previous)<=1e-9,z=previous;return;end
    try
        motors=app.hSI.hMotors;
        phase=tic;
        motors.moveSample([NaN NaN target],async);
        timing.dispatch_s=toc(phase);
        % Controller completion and fresh position reporting can lag the call.
        % Wait for confirmed target arrival; never replay the move or exposure.
        started=tic;
        if async
            while movePending(motors)
                if toc(started)>=5
                    motors.stop();
                    error('WPStage:ZReadback','Asynchronous Z move did not finish within 5 seconds.');
                end
                pause(.01);
            end
            timing.completion_s=toc(started);
        end
        phase=tic;
        while true
            z=wpGetTrackedZ(app);
            if abs(z-target)<=0.1,break;end
            if toc(started)>=5
                error('WPStage:ZReadback','Zeroed sample Z readback %g did not reach target %g um within 5 seconds after move (tolerance 0.1 um).',z,target);
            end
            pause(.05);
        end
        timing.finalReadback_s=toc(phase);
    catch ME
        app.hStage.Position(3)=NaN; % Outcome uncertain; never retain a false Z.
        rethrow(ME);
    end
end

function moving=movePending(motors)
    if isprop(motors,'hMotorXYZ')&&isa(motors.hMotorXYZ{3},'waypointz.Scientifica')
        % Consume the worker's completion message before requirePosition.
        moving=motors.hMotorXYZ{3}.queryMoving();
    else
        moving=isprop(motors,'moveInProgress')&&motors.moveInProgress;
    end
end
