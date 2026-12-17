function testExposureJitter()
% Exercise the exact production poll checks without graphics, NI or hardware.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    motor=StageIntegrationTestMotor(); z=WPZController(struct('hMotors',motor));
    request=z.begin(0);
    app=struct('hSI',struct('acqState','idle'),'Stage',struct( ...
        'ConnectionState','Ready','ControlGeneration',1, ...
        'MotionState','Idle','IsMoving',false));
    wpCheckExposureFaults(app,z,request,1);
    for state={'Settling','Moving','Idle','Settling'}
        app.Stage.MotionState=state{1}; app.Stage.IsMoving=~strcmp(state{1},'Idle');
        wpCheckExposureFaults(app,z,request,1);
    end
    % Genuine connection loss and controller faults remain errors.
    app.Stage.ConnectionState='Reconnecting';
    mustFail(@()wpCheckExposureFaults(app,z,request,1),'WPStage:ConnectionLost');
    app.Stage.ConnectionState='Ready'; motor.Fault='controller failed';
    mustFail(@()wpCheckExposureFaults(app,z,request,1),'WPZ:Fault');
    motor.Fault=''; motor.PendingID=5; motor.Moving=true;
    mustFail(@()wpCheckExposureFaults(app,z,request,1),'WPZ:Moving');
    wpCheckExposureFaults(app,z,request,1,true); % motion is permitted in open loop
    motor.SessionID='changed';
    mustFail(@()wpCheckExposureFaults(app,z,request,1,true),'WPZ:Token');
    disp('Exposure jitter regression passed.');
end
function mustFail(f,id)
    try
        f(); error('Test:Expected','Expected failure.');
    catch err
        assert(strcmp(err.identifier,id),'Expected %s, got %s: %s',id,err.identifier,err.message);
    end
end
