function testChannelZReference()
    app=StageTestApp();guard=onCleanup(@()delete(app));app.hSI=ChannelTestSI();
    app.hStage.Position(3)=118.2;
    app.hSI.hMotors.samplePosition=[0 0 135];
    app.hSI.hMotors.axesPosition=[0 0 14081.5];
    assert(wpGetTrackedZ(app)==135&&app.hStage.Position(3)==135);
    assert(app.hSI.hMotors.QueryCalls==1,'Z read did not query the motor positions');
    z=wpMoveTrackedZ(app,125);
    assert(z==125&&app.hStage.Position(3)==125&&isequal(app.hSI.hMotors.LastAsync,false));
    assert(app.hSI.hMotors.axesPosition(3)==14081.5,'Axes frame was modified');
    motors=app.hSI.hMotors;
    motors.ReadbackDelayQueries=3;calls=motors.MoveCalls;
    assert(wpMoveTrackedZ(app,120)==120,'Delayed readback aborted the move');
    assert(motors.MoveCalls==calls+1,'Delayed readback replayed the move');
    motors.ReadbackDelayQueries=3;calls=motors.MoveCalls;
    [z,timing]=wpMoveTrackedZ(app,119,true);
    assert(z==119,'Async move returned before verified arrival');
    assert(timing.finalReadback_s>=.1,'Delayed verification was not included in the final readback timer');
    assert(isequal(motors.LastAsync,true)&&motors.MoveCalls==calls+1,'Async move was not dispatched exactly once');
    assert(isempty(motors.LastQueryArgs)&&motors.QueryCalls>3,'Z query must use ScanImage''s no-argument API');
    motors.ReadbackDelayQueries=Inf;calls=motors.MoveCalls;
    try
        wpMoveTrackedZ(app,115);error('Test:Expected','Persistent mismatch accepted');
    catch ME
        assert(strcmp(ME.identifier,'WPStage:ZReadback'));
    end
    assert(isnan(app.hStage.Position(3))&&motors.MoveCalls==calls+1);
    motors.PendingSamplePosition=[];motors.ReadbackDelayQueries=0;
    app.hSI.hMotors.samplePosition(3)=0;
    assert(wpGetTrackedZ(app)==0&&app.hStage.Position(3)==0,'New sample zero not respected');
    disp('PASS: sample frame, no-argument Z query, delayed arrival recovery, persistent mismatch timeout, no replay');
end
