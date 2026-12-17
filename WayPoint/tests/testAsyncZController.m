function testAsyncZController()
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    motor=StageIntegrationTestMotor(); z=WPZController(struct('hMotors',motor));
    motor.AutoComplete=false; polls=0;
    % The public fast-Z entry point dispatches without waiting and keeps the
    % shared coordinator/token used by scan arrival and cancellation checks.
    move=moveZaxis_fast(struct('hMotors',motor),4,'Type','absolute', ...
        'Blocking',false,'Controller',z);
    assert(motor.Moving && isequal(move.Controller,z));
    assert(isempty(motor.QueryMasks),'Fast nonblocking dispatch must not query position.');
    assert(isequal(move.Token,z.ActiveToken) && isnan(move.zAfter));
    motor.complete();
    assert(z.await(move.Token)==4);
    cachedQueries=size(motor.QueryMasks,1);
    assert(z.readCached()==4 && size(motor.QueryMasks,1)==cachedQueries);
    before=motor.SubmittedID; queries=size(motor.QueryMasks,1);
    idle=moveZaxis_fast(struct('hMotors',motor),4,'Type','absolute', ...
        'Blocking',false,'Controller',z);
    assert(motor.SubmittedID==before && idle.tMove_s>=0 && idle.zAfter==4);
    assert(size(motor.QueryMasks,1)==queries);
    assert(z.await(idle.Token)==4);


    token=z.begin(5);
    assert(motor.Moving && token.MoveID==motor.SubmittedID);
    assert(z.await(token,@finishAfterTwoPolls)==5 && polls>=2);
    % A stale cache must be refreshed before authorizing output.
    motor.PositionAge_s=2; motor.RefreshAllowed=false;
    mustFail(@()z.await(token),'WayPointZ:UnknownPosition');
    motor.RefreshAllowed=true;
    token=z.begin(6); motor.complete(); motor.PositionAge_s=2;
    assert(z.await(token)==6 && motor.PositionAge_s==0);
    % Session restart and coordinate zero changes invalidate old tokens.
    motor.SessionID='restarted';
    mustFail(@()z.await(token),'WPZ:Token');
    token=z.begin(7); motor.complete();
    motor.hCSSampleRelative.toParentAffine(1,4)=1;
    mustFail(@()z.await(token),'WPZ:Token');
    % A new command supersedes even a successfully completed old command.
    token=z.begin(8); motor.complete(); z.begin(9); motor.complete();
    mustFail(@()z.await(token),'WPZ:Token');
    % Cancellation services the caller while moving and confirms a stop.
    token=z.begin(10); before=motor.StopCount;
    mustFail(@()z.await(token,@cancel),'WPStage:Cancelled');
    assert(motor.StopCount>before && ~motor.Moving);
    % Faults, external displacement and stale telemetry block exposure.
    token=z.begin(11); motor.complete(); motor.samplePosition(3)=12;
    mustFail(@()z.assertAt(token),'WPZ:Position');
    motor.samplePosition(3)=11; motor.PositionAge_s=1;
    mustFail(@()z.assertAt(token),'WPZ:Stale');
    motor.Fault='controller lost';
    mustFail(@()z.assertAt(token),'WPZ:Fault');
    disp('Async Z controller passed.');
    function finishAfterTwoPolls()
        polls=polls+1;
        if polls==2, motor.complete(); end
    end
    function cancel(), error('WPStage:Cancelled','cancelled'); end
end
function mustFail(f,id)
    try
        f(); error('Test:Expected','Expected failure.');
    catch err
        assert(strcmp(err.identifier,id),'Expected %s, got %s: %s',id,err.identifier,err.message);
    end
end
