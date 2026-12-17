function wpCheckExposureFaults(app,z,request,control,openLoop)
    if nargin<5, openLoop=false; end
% Monitor explicit faults/commands, not position-derived XY motion labels.
% Arrival and position tolerance are checked before exposure.
    if ~strcmpi(app.hSI.acqState,'idle')
        error('WPScan:ScanImageBusy','ScanImage became active during WayPoint playback.');
    end
    state=z.healthy();
    if ~strcmp(app.Stage.ConnectionState,'Ready') || app.Stage.ControlGeneration~=control
        error('WPStage:ConnectionLost','XY control connection changed during exposure.');
    end
    if ~strcmp(state.SessionID,request.SessionID)
        error('WPZ:Token','Z controller session changed during exposure.');
    end
    if ~openLoop && (state.Moving || state.PendingID~=0 || ...
            ~strcmp(state.SessionID,request.SessionID) || state.SubmittedID~=request.MoveID)
        error('WPZ:Moving','Z motion or controller session changed during exposure.');
    end
    % IsMoving also includes Settling and can be set by encoder jitter. It
    % is not evidence that a new XY move command has been dispatched.
end
