function testVirtualStage()
% Deterministic client tests; no controller, worker process, or timers needed.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'movement','virtualstage'));
    now=0; sent={}; events={};
    stage=VirtualStage(@send,'Clock',@clock,'StartTimer',false);
    cleanup=onCleanup(@() delete(stage));
    listeners=[addlistener(stage,'MoveCompleted',@completed), ...
        addlistener(stage,'PositionChanged',@positionChanged)]; %#ok<NASGU>
    assert(all(isnan(stage.Position)) && ~stage.IsReady);
    assert(contains(stage.failedChecks(),'VirtualStage.assertReady'));
    assert(contains(stage.failedChecks(),'freshness limit 1.000 s'));
    assert(contains(stage.failedChecks(),'heartbeat age Inf s > timeout 3.000 s'));
    connectID=stage.connect(); assert(strcmp(stage.ConnectionState,'Connecting'));
    assert(strcmp(stage.connect(),connectID));
    s=VirtualStage.initialState();
    s.Position=[10 20]; s.PositionValid=true; s.PositionSource='Encoder';
    s.CoordinateReferenceID='ref1'; s.ConnectionState='Ready';
    s.MotionState='Idle'; s.MotionSource='None'; s.SettingsValid=true; s.Settled=true;
    m=struct('Type','Handshake','CommandID',connectID,'Validated',true, ...
        'ProtocolVersion',1,'SessionID','session1','SequenceNumber',1, ...
        'State',s,'SampleAge_s',0,'TransportDelayBound_s',0.01);
    stage.receive(m); assert(stage.IsReady && stage.IsSettled);
    assert(isequal(stage.Position,[10 20]));
    d=stage.diagnostics();
    assert(strcmp(d.Axis,'XY') && strcmp(d.Motion,'Idle'));
    assert(abs(d.PositionAge_s-.01)<1e-9);
    assert(d.HeartbeatAge_s==0 && d.HeartbeatTimeout_s==3);
    assert(isstruct(d.Transport) && contains(stage.diagnosticText(),'PositionAge_s'));

    stage.setOrigin(); assert(isequal(stage.UserPosition,[0 0]));
    id=stage.moveBy([3 4]); assert(all(isnan(stage.TargetPosition)));
    assert(isequal(sent{end}.Payload.Delta,[3 4]));
    s.TargetPosition=[13 24]; s.MotionState='Moving'; s.MotionSource='Command'; s.ActiveMoveID=id; s.Settled=false;
    accept=struct('Type','Accepted','SessionID','session1','CommandID',id, ...
        'SequenceNumber',2,'State',s,'SampleAge_s',0,'TransportDelayBound_s',0.01);
    stage.receive(accept); assert(stage.IsMoving && ~stage.IsReady);
    assert(contains(stage.failedChecks(),'motion=Moving (required Idle; state check, no timeout)'));
    stage.retry(id); assert(strcmp(sent{end}.CommandID,id));
    timed=stage.waitForMove(id,0); assert(strcmp(timed.Status,'WaitTimedOut'));
    assert(isempty(stage.getResult(id)));
    s.Position=[13 24]; s.MotionState='Idle'; s.MotionSource='None'; s.ActiveMoveID=''; s.Settled=true;
    result=struct('Type','Result','SessionID','session1','CommandID',id, ...
        'SequenceNumber',3,'State',s,'SampleAge_s',0,'TransportDelayBound_s',0.01, ...
        'Result',struct('Status','Succeeded','Code','Reached','CompletionQuality','EncoderVerified'));
    stage.receive(result); stage.receive(result);
    assert(isscalar(events) && strcmp(events{1},id));
    assert(strcmp(stage.getResult(id).Status,'Succeeded'));
    assert(isequal(stage.Position,[13 24]));
    stale=accept; stale.Type='Snapshot'; stage.receive(stale);
    assert(isequal(stage.Position,[13 24]));
    % Unsolicited session changes and old heartbeats cannot restore state.
    stale.SessionID='untrusted'; stale.SequenceNumber=100; stage.receive(stale);
    assert(strcmp(stage.SessionID,'session1'));
    id2=stage.moveTo([15 25]);
    now=2; stage.service();
    assert(~stage.PositionValid && strcmp(stage.ConnectionState,'Ready'));
    assert(isempty(stage.getResult(id2))); % stale data does not invent a socket loss
    assert(strcmp(stage.State.LastError.Code,'FeedbackStale'));
    assert(isequal(stage.Position,[13 24]));
    % Reconnect to a new reference: retain numbers, inhibit moves until origin acknowledged.
    connectID=stage.connect(); m.CommandID=connectID; m.SessionID='session2';
    m.State=s; m.State.CoordinateReferenceID='ref2'; m.SequenceNumber=1;
    stage.receive(m); assert(~stage.IsReady && stage.PositionValid);
    stage.resetOrigin(); assert(stage.IsReady);
    % Rejection leaves the previously accepted target unchanged.
    rejectedID=stage.moveTo([999 999]); oldTarget=stage.TargetPosition;
    rejected=struct('Type','Result','SessionID','session2','CommandID',rejectedID, ...
        'Result',struct('Status','Rejected','Code','SoftLimit'));
    stage.receive(rejected);
    assert(strcmp(stage.getResult(rejectedID).Status,'Rejected'));
    assert(isequal(stage.TargetPosition,oldTarget));
    % Malformed complete snapshots cannot partially overwrite state.
    invalid=struct('Type','Snapshot','SessionID','session2','SequenceNumber',2, ...
        'State',rmfield(m.State,'Position'),'SampleAge_s',0,'TransportDelayBound_s',0);
    try
        stage.receive(invalid); error('Test:Expected','Invalid snapshot accepted');
    catch err
        assert(strcmp(err.identifier,'VirtualStage:Protocol'));
    end
    assert(stage.SequenceNumber==1);
    % Stationary feedback remains fresh without redundant position callbacks.
    before=numel(sent); stage.refresh(); assert(numel(sent)==before+1);
    % A listener command must run only after the event batch is committed.
    listener=addlistener(stage,'TargetChanged',@(~,~) stage.stop()); %#ok<NASGU>
    id3=stage.moveTo([30 40]);
    s=m.State; s.TargetPosition=[30 40]; s.ActiveMoveID=id3; s.MotionState='Moving';
    accept.State=s; accept.SessionID='session2'; accept.CommandID=id3; accept.SequenceNumber=2;
    stage.receive(accept);
    assert(strcmp(sent{end}.CommandType,'stop'));
    stage.transportLost('test loss');
    assert(strcmp(stage.getResult(id3).Status,'UnknownOutcome'));
    % A COMP failure is delivered even before a worker session is established.
    failed=VirtualStage(@send,'Clock',@clock,'StartTimer',false);
    failedCleanup=onCleanup(@() delete(failed));
    failedID=failed.connect();
    failed.receive(struct('Type','Result','SessionID','failed-session','CommandID',failedID, ...
        'Result',struct('Status','Rejected','Code','COMPVerificationFailed','Message','COMP readback was 1')));
    assert(strcmp(failed.ConnectionState,'Faulted') && ~failed.IsReady);
    assert(strcmp(failed.LastError.Code,'COMPVerificationFailed'));
    fprintf('testVirtualStage passed\n');
    function send(e), sent{end+1}=e; end
    function t=clock(), t=now; end
    function completed(~,e)
        assert(isequal(e.State.Position,stage.Position));
        events{end+1}=e.CommandID;
    end
    function positionChanged(~,e)
        assert(isequaln(e.State.Position,stage.Position));
    end
end
