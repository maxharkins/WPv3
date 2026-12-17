classdef VirtualStage < handle
    % Cached XY client. The external worker owns Micro-Manager and hardware.
    % SendFcn(envelope) must enqueue without blocking. Deliver decoded worker
    % messages through receive(); optional PumpFcn services the transport.
    properties (Dependent, SetAccess = private)
        Position
        TargetPosition
        ZeroOffset
        ConnectionState
        MotionState
        MotionSource
        PositionValid
        PositionSource
        CoordinateReferenceID
        LastSampleTime
        LastHardwareContact
        LastHeartbeat
        ActiveMoveID
        LastMoveResult
        SessionID
        SequenceNumber
        LimitState
        LastError
        ActiveFaults
        HardwareInfo
        Settings
        SettingsRevision
        ControlGeneration
        UserPosition
        IsConnected
        IsMoving
        IsReady
        IsSettled
        IsStale
        PositionAge_ms
        DistanceToTarget
        State
    end
    properties (SetAccess = private)
        ClientID
        LocalRevision = 0
    end
    properties (Access = private)
        Cache
        SendFcn
        PumpFcn
        DiagnosticsFcn
        Clock
        Timer = []
        Commands
        Queue = {}
        Dispatching = false
        ReceivedAt = -Inf
        SampleAge = Inf
        HeartbeatAt = -Inf
        HeartbeatCounter = -1
        OriginReference = ''
        ConnectID = ''
        DisconnectPending = false
    end
    events
        StateChanged
        ConnectionChanged
        FaultChanged
        LimitChanged
        OriginChanged
        TargetChanged
        MotionChanged
        PositionChanged
        CommandAccepted
        CommandRejected
        CommandFinished
        MoveCompleted
        MoveFailed
    end
    methods
        function obj = VirtualStage(sendFcn, varargin)
            p = inputParser;
            addRequired(p, 'sendFcn', @(x) isa(x,'function_handle'));
            addParameter(p,'PumpFcn',@() [],@(x) isa(x,'function_handle'));
            addParameter(p,'DiagnosticsFcn',@() struct(),@(x) isa(x,'function_handle'));
            addParameter(p,'Clock',[],@(x) isempty(x) || isa(x,'function_handle'));
            addParameter(p,'StartTimer',true,@islogical);
            parse(p,sendFcn,varargin{:});
            obj.SendFcn = sendFcn;
            obj.PumpFcn = p.Results.PumpFcn;
            obj.DiagnosticsFcn = p.Results.DiagnosticsFcn;
            epoch = tic;
            obj.Clock = p.Results.Clock;
            if isempty(obj.Clock), obj.Clock = @() toc(epoch); end
            obj.ClientID = char(java.util.UUID.randomUUID());
            obj.Commands = containers.Map('KeyType','char','ValueType','any');
            obj.Cache = VirtualStage.initialState();
            if p.Results.StartTimer
                obj.Timer = timer('ExecutionMode','fixedSpacing','Period',0.1, ...
                    'BusyMode','drop','TimerFcn',@(~,~) obj.service());
                start(obj.Timer);
            end
        end
        function delete(obj)
            if ~isempty(obj.Timer)
                stop(obj.Timer); delete(obj.Timer);
            end
            % Destruction never claims a successful stop. Worker lease expiry
            % must independently stop abandoned motion.
        end
        function id = connect(obj)
            if ~isempty(obj.ConnectID) && obj.Commands.isKey(obj.ConnectID)
                c = obj.Commands(obj.ConnectID);
                if isempty(c.Result), id = obj.ConnectID; return; end
            end
            id = obj.submit('connect',struct('KnownCommandIDs',{obj.Commands.keys}));
            obj.ConnectID = id;
        end
        function id = disconnect(obj), id = obj.submit('disconnect',struct()); end
        function id = moveTo(obj,xy,expectedGeneration)
            xy = VirtualStage.xy(xy); obj.service(); obj.assertReady();
            if nargin>=3 && obj.ControlGeneration~=expectedGeneration
                error('WPStage:OwnershipChanged','XY control reconnected before the planned move. The run was stopped.');
            end
            id = obj.submit('moveTo',struct('Position',xy));
        end
        function id = moveToAssumed(obj,xy,expectedGeneration)
            xy=VirtualStage.xy(xy); obj.service();
            if obj.ControlGeneration~=expectedGeneration
                error('WPStage:OwnershipChanged','XY control changed before asynchronous acquisition move.');
            end
            if ~strcmp(obj.ConnectionState,'Ready') || ~isempty(obj.ActiveFaults) || ...
                    ~obj.Cache.SettingsValid || obj.DisconnectPending || ...
                    ~strcmp(obj.OriginReference,obj.CoordinateReferenceID)
                obj.assertReady();
            end
            id=obj.submit('moveTo',struct('Position',xy,'QueueDuringAcquisition',true));
        end
        function id = moveBy(obj,delta)
            delta = VirtualStage.xy(delta); obj.service(); obj.assertReady();
            id = obj.submit('moveBy',struct('Delta',delta));
        end
        function id = jog(obj,delta)
            delta = VirtualStage.xy(delta); obj.service(); obj.assertReady();
            id = obj.submit('jog',struct('Delta',delta));
        end
        function id = stop(obj), id = obj.submit('stop',struct()); end
        function id = refresh(obj), id = obj.submit('refresh',struct()); end
        function id = configure(obj,settings)
            validateattributes(settings,{'struct'},{'scalar'});
            id = obj.submit('configure',settings);
        end
        function setOrigin(obj), obj.enqueue(@() obj.changeOrigin(false)); end
        function resetOrigin(obj), obj.enqueue(@() obj.changeOrigin(true)); end
        function d = diagnostics(obj)
            % Cached only: never pump, refresh, or change hardware on failure.
            d=struct('Axis','XY','Connection',obj.ConnectionState, ...
                'Motion',obj.MotionState,'Position_um',obj.Position, ...
                'Target_um',obj.TargetPosition,'Offset_um',obj.Position-obj.TargetPosition, ...
                'PositionAge_s',obj.PositionAge_ms/1000, ...
                'PositionStaleTimeout_s',obj.Settings.PositionStaleTimeout_s, ...
                'HeartbeatAge_s',obj.Clock()-obj.HeartbeatAt, ...
                'HeartbeatTimeout_s',obj.Settings.HeartbeatTimeout_s, ...
                'ActiveMoveID',obj.ActiveMoveID,'SessionID',obj.SessionID, ...
                'Settings',obj.Settings,'LastError',obj.LastError, ...
                'ActiveFaults',{obj.ActiveFaults});
            d.Transport=obj.DiagnosticsFcn();
        end
        function text = diagnosticText(obj)
            text=jsonencode(obj.diagnostics(),'ConvertInfAndNaN',false);
        end
        function text = failedChecks(obj)
            checks={};
            if obj.Clock()-obj.HeartbeatAt>obj.Settings.HeartbeatTimeout_s
                checks{end+1}=sprintf('heartbeat age %.3f s > timeout %.3f s',obj.Clock()-obj.HeartbeatAt,obj.Settings.HeartbeatTimeout_s);
            end
            if obj.IsStale
                checks{end+1}=sprintf('position age %.3f s > freshness limit %.3f s (Inf means no sample)',obj.PositionAge_ms/1000,obj.Settings.PositionStaleTimeout_s);
            end
            if ~strcmp(obj.ConnectionState,'Ready'), checks{end+1}=['connection=' obj.ConnectionState ' (required Ready)']; end
            if ~strcmp(obj.MotionState,'Idle'), checks{end+1}=['motion=' obj.MotionState ' (required Idle; state check, no timeout)']; end
            if ~isempty(obj.ActiveMoveID), checks{end+1}=['unresolved move ' obj.ActiveMoveID]; end
            if ~obj.Cache.PositionValid, checks{end+1}='hardware position invalid'; end
            if ~isempty(obj.ActiveFaults), checks{end+1}='active hardware fault'; end
            if ~obj.Cache.SettingsValid, checks{end+1}='settings invalid'; end
            if ~strcmp(obj.OriginReference,obj.CoordinateReferenceID) || isempty(obj.CoordinateReferenceID), checks{end+1}='coordinate reference unacknowledged'; end
            if obj.DisconnectPending, checks{end+1}='disconnect pending'; end
            text=['XY readiness check failed at VirtualStage.assertReady: ' strjoin(checks,'; ')];
            if isfield(obj.LastError,'Message') && ~isempty(obj.LastError.Message)
                text=[text '. Last failure: ' obj.LastError.Message];
            end
        end
        function assertReady(obj)
            if ~obj.IsReady
                error('VirtualStage:NotReady', ...
                    ['%s\nStage inhibited: connection=%s, motion=%s, valid=%d, stale=%d, origin=%d, faults=%d, ' ...
                    'settingsValid=%d, activeMove=%d, disconnectPending=%d.\nXY diagnostics: %s'], ...
                    obj.failedChecks(),obj.ConnectionState,obj.MotionState,obj.PositionValid,obj.IsStale, ...
                    strcmp(obj.OriginReference,obj.CoordinateReferenceID),~isempty(obj.ActiveFaults), ...
                    obj.Cache.SettingsValid,~isempty(obj.ActiveMoveID),obj.DisconnectPending,obj.diagnosticText());
            end
        end
        function result = getResult(obj,id)
            c = obj.command(id); result = c.Result;
        end
        function retry(obj,id)
            c = obj.command(id);
            if ~strcmp(c.Envelope.SessionID,obj.SessionID) || ~isempty(c.Result)
                error('VirtualStage:Retry','Only unresolved same-session commands can be retried.');
            end
            obj.enqueue(@() obj.send(c.Envelope));
        end
        function result = waitForMove(obj,id,timeout_s)
            validateattributes(timeout_s,{'numeric'},{'scalar','finite','nonnegative'});
            c = obj.command(id);
            if ~VirtualStage.isMove(c.Envelope.CommandType)
                error('VirtualStage:NotMove','ID is not a move.');
            end
            if obj.Dispatching, error('VirtualStage:ReentrantWait','Cannot wait inside a listener.'); end
            started = obj.Clock();
            while true
                result = obj.getResult(id);
                if ~isempty(result), return; end
                if obj.Clock()-started >= timeout_s
                    result = struct('CommandID',id,'Status','WaitTimedOut'); return;
                end
                obj.service(); drawnow; pause(0.005);
            end
        end
        function receive(obj,message)
            % Called by a transport callback on MATLAB's execution thread.
            validateattributes(message,{'struct'},{'scalar'});
            obj.enqueue(@() obj.applyMessage(message));
        end
        function service(obj)
            try
                obj.PumpFcn();
                if isvalid(obj), obj.enqueue(@() obj.checkHealth()); end
            catch err
                if isvalid(obj), obj.transportLost(err.message); end
            end
        end
        function transportLost(obj,reason)
            obj.enqueue(@() obj.loseConnection(reason));
        end
        function value = get.State(obj)
            value = obj.Cache;
            value.LastHeartbeat = obj.HeartbeatAt;
            value.PositionValid = obj.PositionValid;
            value.PositionAge_ms = obj.PositionAge_ms;
        end
        function v=get.Position(obj), v=obj.Cache.Position; end
        function v=get.TargetPosition(obj), v=obj.Cache.TargetPosition; end
        function v=get.ZeroOffset(obj), v=obj.Cache.ZeroOffset; end
        function v=get.ConnectionState(obj), v=obj.Cache.ConnectionState; end
        function v=get.MotionState(obj), v=obj.Cache.MotionState; end
        function v=get.MotionSource(obj), v=obj.Cache.MotionSource; end
        function v=get.PositionSource(obj), v=obj.Cache.PositionSource; end
        function v=get.CoordinateReferenceID(obj), v=obj.Cache.CoordinateReferenceID; end
        function v=get.ControlGeneration(obj), v=obj.Cache.ControlGeneration; end
        function v=get.LastSampleTime(obj), v=obj.Cache.LastSampleTime; end
        function v=get.LastHardwareContact(obj), v=obj.Cache.LastHardwareContact; end
        function v=get.LastHeartbeat(obj), v=obj.HeartbeatAt; end
        function v=get.ActiveMoveID(obj), v=obj.Cache.ActiveMoveID; end
        function v=get.LastMoveResult(obj), v=obj.Cache.LastMoveResult; end
        function v=get.SessionID(obj), v=obj.Cache.SessionID; end
        function v=get.SequenceNumber(obj), v=obj.Cache.SequenceNumber; end
        function v=get.LimitState(obj), v=obj.Cache.LimitState; end
        function v=get.LastError(obj), v=obj.Cache.LastError; end
        function v=get.ActiveFaults(obj), v=obj.Cache.ActiveFaults; end
        function v=get.HardwareInfo(obj), v=obj.Cache.HardwareInfo; end
        function v=get.Settings(obj), v=obj.Cache.Settings; end
        function v=get.SettingsRevision(obj), v=obj.Cache.SettingsRevision; end
        function v=get.UserPosition(obj), v=obj.Position-obj.ZeroOffset; end
        function v=get.PositionAge_ms(obj)
            v=1000*(obj.SampleAge+max(0,obj.Clock()-obj.ReceivedAt));
        end
        function v=get.IsStale(obj)
            v=~isfinite(obj.PositionAge_ms) || obj.PositionAge_ms>1000*obj.Settings.PositionStaleTimeout_s;
        end
        function v=get.IsConnected(obj)
            v=strcmp(obj.ConnectionState,'Ready') && ...
                obj.Clock()-obj.HeartbeatAt<=obj.Settings.HeartbeatTimeout_s;
        end
        function v=get.PositionValid(obj)
            v=obj.Cache.PositionValid && obj.IsConnected && ~obj.IsStale;
        end
        function v=get.IsMoving(obj), v=ismember(obj.MotionState,{'Moving','Settling','Stopping'}); end
        function v=get.IsReady(obj)
            v=obj.PositionValid && strcmp(obj.MotionState,'Idle') && ...
                isempty(obj.ActiveFaults) && ~obj.DisconnectPending && ...
                isempty(obj.ActiveMoveID) && obj.Cache.SettingsValid && ...
                ~isempty(obj.CoordinateReferenceID) && strcmp(obj.OriginReference,obj.CoordinateReferenceID);
        end
        function v=get.IsSettled(obj)
            v=obj.PositionValid && strcmp(obj.MotionState,'Idle') && obj.Cache.Settled;
        end
        function v=get.DistanceToTarget(obj)
            v=NaN;
            if obj.PositionValid && all(isfinite(obj.TargetPosition)), v=norm(obj.Position-obj.TargetPosition); end
        end
    end
    methods (Access = private)
        function id = submit(obj,type,payload)
            id = char(java.util.UUID.randomUUID());
            envelope = struct('ProtocolVersion',1,'ClientID',obj.ClientID, ...
                'CommandID',id,'SessionID',obj.SessionID,'CommandType',type, ...
                'Payload',payload,'SettingsRevision',obj.SettingsRevision);
            obj.Commands(id)=struct('Envelope',envelope,'Accepted',false,'Result',[]);
            obj.enqueue(@() obj.beginCommand(envelope));
        end
        function beginCommand(obj,e)
            if ~strcmp(e.CommandType,'connect') && ...
                    (isempty(obj.SessionID) || strcmp(obj.ConnectionState,'Disconnected'))
                obj.finish(e.CommandID,struct('Status','Rejected','Code','Disconnected'),{}); return;
            end
            if ~strcmp(e.CommandType,'connect') && ~strcmp(e.SessionID,obj.SessionID)
                obj.finish(e.CommandID,struct('Status','Rejected','Code','SessionChanged'),{}); return;
            end
            prev=obj.State;
            if strcmp(e.CommandType,'connect')
                obj.Cache.ConnectionState='Connecting'; obj.DisconnectPending=false;
            elseif strcmp(e.CommandType,'disconnect')
                obj.DisconnectPending=true;
            end
            obj.publish(prev,'',[],{});
            obj.send(e);
        end
        function send(obj,e)
            try
                obj.SendFcn(e);
            catch err
                obj.loseConnection(err.message);
            end
        end
        function enqueue(obj,action)
            obj.Queue{end+1}=action;
            if obj.Dispatching, return; end
            obj.Dispatching=true;
            cleanup=onCleanup(@() obj.endDispatch());
            while isvalid(obj) && ~isempty(obj.Queue)
                action=obj.Queue{1}; obj.Queue(1)=[]; action();
            end
        end
        function endDispatch(obj)
            if isvalid(obj), obj.Dispatching=false; end
        end
        function c=command(obj,id)
            id=char(id);
            if ~obj.Commands.isKey(id), error('VirtualStage:UnknownCommand','Unknown command ID.'); end
            c=obj.Commands(id);
        end
        function changeOrigin(obj,reset)
            if ~obj.PositionValid || isempty(obj.CoordinateReferenceID)
                error('VirtualStage:InvalidPosition','Origin requires fresh validated feedback.');
            end
            prev=obj.State;
            if reset, obj.Cache.ZeroOffset=[0 0]; else, obj.Cache.ZeroOffset=obj.Position; end
            obj.OriginReference=obj.CoordinateReferenceID;
            obj.publish(prev,'',[],{'OriginChanged'});
        end
        function applyMessage(obj,m)
            if ~isfield(m,'Type'), error('VirtualStage:Protocol','Missing message Type.'); end
            if strcmp(m.Type,'TransportLost'), obj.loseConnection(m.Reason); return; end
            if strcmp(m.Type,'Handshake')
                c=obj.command(m.CommandID);
                if ~strcmp(c.Envelope.CommandType,'connect') || ~isempty(c.Result), return; end
                if ~m.Validated || m.ProtocolVersion~=1 || isempty(m.SessionID)
                    error('VirtualStage:Protocol','Invalid worker handshake.');
                end
                obj.validateSnapshot(m.State);
                validateattributes(m.SequenceNumber,{'numeric'},{'scalar','integer','finite','nonnegative'});
                validateattributes(m.SampleAge_s,{'numeric'},{'scalar','real','nonnegative'});
                validateattributes(m.TransportDelayBound_s,{'numeric'},{'scalar','real','nonnegative'});
                if ~strcmp(obj.SessionID,m.SessionID)
                    obj.resolveUnknown('Worker session changed',m.CommandID);
                    obj.Cache.SessionID=m.SessionID; obj.Cache.SequenceNumber=-1;
                    obj.HeartbeatCounter=-1;
                end
                obj.HeartbeatAt=obj.Clock();
                obj.Cache.ControlGeneration=obj.Cache.ControlGeneration+1;
                obj.applySnapshot(m);
                if isvalid(obj), obj.finish(m.CommandID,struct('Status','Succeeded','Code','Connected'),{}); end
                return;
            end
            % Failed connects may precede establishment of any worker session.
            if strcmp(m.Type,'Result') && obj.Commands.isKey(m.CommandID)
                pending=obj.Commands(m.CommandID);
                if strcmp(pending.Envelope.CommandType,'connect') && isempty(pending.Result)
                    prev=obj.State;
                    if strcmp(m.Result.Code,'COMPVerificationFailed')
                        obj.Cache.ConnectionState='Faulted';
                    else
                        obj.Cache.ConnectionState='Reconnecting';
                    end
                    obj.Cache.LastError=m.Result;
                    obj.finish(m.CommandID,m.Result,{},prev);
                    return;
                end
            end
            if ~isfield(m,'SessionID') || ~strcmp(m.SessionID,obj.SessionID) || isempty(obj.SessionID), return; end
            switch m.Type
                case 'Heartbeat'
                    if m.Counter>obj.HeartbeatCounter
                        obj.HeartbeatCounter=m.Counter; obj.HeartbeatAt=obj.Clock();
                        obj.Cache.LastHeartbeat=obj.HeartbeatAt;
                    end
                case 'Snapshot'
                    obj.applySnapshot(m);
                case 'Accepted'
                    c=obj.command(m.CommandID);
                    if c.Accepted || ~isempty(c.Result), return; end
                    if VirtualStage.isMove(c.Envelope.CommandType)
                        if ~isfield(m,'State') || ~strcmp(m.State.ActiveMoveID,m.CommandID) || ...
                                ~all(isfinite(m.State.TargetPosition))
                            error('VirtualStage:Protocol','Move acceptance requires its resolved target and active ID.');
                        end
                    end
                    prev=obj.State;
                    if isfield(m,'State'), obj.applySnapshot(m,false); end
                    c.Accepted=true; obj.Commands(m.CommandID)=c;
                    obj.publish(prev,m.CommandID,[],{'CommandAccepted'});
                case 'Result'
                    c=obj.command(m.CommandID);
                    if ~isempty(c.Result), obj.ack(m.CommandID); return; end
                    validatestring(m.Result.Status,{'Succeeded','Rejected','Cancelled','Failed','TimedOut','UnknownOutcome'});
                    if strcmp(m.Result.Status,'Succeeded') && VirtualStage.isMove(c.Envelope.CommandType) && ~c.Accepted
                        error('VirtualStage:Protocol','Move result arrived before acceptance.');
                    end
                    prev=obj.State;
                    if isfield(m,'State'), obj.applySnapshot(m,false); end
                    obj.finish(m.CommandID,m.Result,{},prev); obj.ack(m.CommandID);
                otherwise
                    error('VirtualStage:Protocol','Unknown worker message type.');
            end
        end
        function validateSnapshot(~,s)
            required={'Position','TargetPosition','ConnectionState','MotionState','MotionSource', ...
                'PositionValid','PositionSource','CoordinateReferenceID','LastSampleTime', ...
                'LastHardwareContact','ActiveMoveID','LimitState','LastError','ActiveFaults', ...
                'HardwareInfo','Settings','SettingsRevision','SettingsValid','Settled'};
            if ~all(isfield(s,required)), error('VirtualStage:Protocol','Incomplete worker snapshot.'); end
            validateattributes(s.Position,{'numeric'},{'real','size',[1 2]});
            validateattributes(s.TargetPosition,{'numeric'},{'real','size',[1 2]});
            validateattributes(s.PositionValid,{'logical'},{'scalar'});
            validateattributes(s.SettingsValid,{'logical'},{'scalar'});
            validateattributes(s.Settled,{'logical'},{'scalar'});
            validatestring(s.PositionSource,{'Encoder','ControllerReported','Estimated','Unknown'});
            validatestring(s.MotionSource,{'None','Command','External','Unknown'});
            validatestring(s.ConnectionState,{'Disconnected','Connecting','Ready','Reconnecting','Faulted'});
            validatestring(s.MotionState,{'Unknown','Idle','Moving','Settling','Stopping'});
            validateattributes(s.Settings.PositionStaleTimeout_s,{'numeric'},{'scalar','finite','positive'});
            validateattributes(s.Settings.HeartbeatTimeout_s,{'numeric'},{'scalar','finite','positive'});
            if s.PositionValid && (~all(isfinite(s.Position)) || isempty(s.CoordinateReferenceID) || strcmp(s.PositionSource,'Unknown'))
                error('VirtualStage:Protocol','Valid feedback requires finite XY and a reference.');
            end
        end
        function applySnapshot(obj,m,emit)
            if nargin<3, emit=true; end
            validateattributes(m.SequenceNumber,{'numeric'},{'scalar','integer','finite','nonnegative'});
            if m.SequenceNumber<=obj.SequenceNumber, return; end
            obj.validateSnapshot(m.State);
            validateattributes(m.SampleAge_s,{'numeric'},{'scalar','nonnegative'});
            validateattributes(m.TransportDelayBound_s,{'numeric'},{'scalar','nonnegative'});
            prev=obj.State;
            firstReference=isempty(obj.CoordinateReferenceID);
            fields=fieldnames(m.State);
            % Allow-list: never let worker overwrite MATLAB origin or result ledger.
            excluded={'ZeroOffset','LastMoveResult','LastHeartbeat','SessionID','SequenceNumber','PositionAge_ms','ControlGeneration'};
            for k=1:numel(fields)
                f=fields{k};
                if isfield(obj.Cache,f) && ~ismember(f,excluded), obj.Cache.(f)=m.State.(f); end
            end
            obj.Cache.SequenceNumber=m.SequenceNumber;
            obj.Cache.LastHeartbeat=obj.HeartbeatAt;
            obj.ReceivedAt=obj.Clock();
            obj.SampleAge=m.SampleAge_s+m.TransportDelayBound_s;
            if firstReference, obj.OriginReference=obj.CoordinateReferenceID; end
            if strcmp(obj.ConnectionState,'Disconnected'), obj.DisconnectPending=false; end
            if emit, obj.publish(prev,'',[],{}); end
        end
        function finish(obj,id,result,extra,prev)
            c=obj.command(id);
            if ~isempty(c.Result), return; end
            validatestring(result.Status,{'Succeeded','Rejected','Cancelled','Failed','TimedOut','UnknownOutcome'});
            if nargin<5, prev=obj.State; end
            result.CommandID=id; result.SessionID=c.Envelope.SessionID;
            if strcmp(c.Envelope.CommandType,'connect'), result.SessionID=obj.SessionID; end
            result.CommandType=c.Envelope.CommandType;
            c.Result=result; obj.Commands(id)=c;
            if strcmp(obj.ActiveMoveID,id), obj.Cache.ActiveMoveID=''; end
            if strcmp(c.Envelope.CommandType,'disconnect'), obj.DisconnectPending=false; end
            names=extra;
            if strcmp(result.Status,'Rejected'), names{end+1}='CommandRejected'; end
            names{end+1}='CommandFinished';
            if VirtualStage.isMove(c.Envelope.CommandType)
                obj.Cache.LastMoveResult=result;
                if strcmp(result.Status,'Succeeded'), names{end+1}='MoveCompleted';
                else, names{end+1}='MoveFailed'; end
            end
            obj.publish(prev,id,result,names);
        end
        function ack(obj,id)
            if ~isvalid(obj), return; end
            obj.send(struct('ProtocolVersion',1,'ClientID',obj.ClientID, ...
                'SessionID',obj.SessionID,'CommandType','ackResult','CommandID',id));
        end
        function resolveUnknown(obj,reason,except)
            if ~isvalid(obj), return; end
            ids=obj.Commands.keys;
            for k=1:numel(ids)
                if ~isvalid(obj), return; end
                c=obj.Commands(ids{k});
                if isempty(c.Result) && ~strcmp(ids{k},except)
                    obj.finish(ids{k},struct('Status','UnknownOutcome', ...
                        'Code','ConnectionLost','Message',reason,'FinalMotionCertainty','Unknown'),{});
                end
            end
        end
        function loseConnection(obj,reason)
            if ismember(obj.ConnectionState,{'Disconnected','Faulted'}), return; end
            prev=obj.State;
            obj.Cache.ConnectionState='Reconnecting'; obj.Cache.MotionState='Unknown';
            obj.Cache.MotionSource='Unknown'; obj.Cache.PositionValid=false; obj.Cache.Settled=false;
            obj.Cache.LastError=struct('Code','ConnectionLost','Message',reason);
            obj.publish(prev,'',[],{});
            obj.resolveUnknown(reason,'');
        end
        function checkHealth(obj)
            if strcmp(obj.ConnectionState,'Ready') && (~obj.IsConnected || obj.IsStale)
                % Freshness inhibits motion through IsReady. It does not
                % establish that an otherwise live TCP connection was lost.
                prev=obj.State;
                obj.Cache.LastError=struct('Code','FeedbackStale', ...
                    'Message','Waiting for fresh XY feedback before the next move or exposure.');
                obj.publish(prev,'',[],{});
            end
        end
        function publish(obj,prev,id,result,extra)
            current=obj.State;
            names={};
            pairs={'ConnectionChanged',{'ConnectionState'}; 'FaultChanged',{'ActiveFaults','LastError'}; ...
                'LimitChanged',{'LimitState'}; 'OriginChanged',{'ZeroOffset','CoordinateReferenceID'}; ...
                'TargetChanged',{'TargetPosition'}; 'MotionChanged',{'MotionState','MotionSource'}; ...
                'PositionChanged',{'Position'}};
            % Age-only refreshes do not trigger graphics updates.
            comparable=current; old=prev;
            comparable=rmfield(comparable,'PositionAge_ms'); old=rmfield(old,'PositionAge_ms');
            if ~isequaln(comparable,old), names={'StateChanged'}; end
            for k=1:size(pairs,1)
                ff=pairs{k,2}; changed=false;
                for j=1:numel(ff), changed=changed || ~isequaln(current.(ff{j}),prev.(ff{j})); end
                if changed, names{end+1}=pairs{k,1}; end %#ok<AGROW>
            end
            names=unique([names extra],'stable');
            if isempty(names), return; end
            obj.LocalRevision=obj.LocalRevision+1;
            data=VirtualStageEventData(current,prev,obj.LocalRevision,id,result);
            for k=1:numel(names)
                if ~isvalid(obj), return; end
                try
                    notify(obj,names{k},data);
                catch err
                    if isvalid(obj), warning('VirtualStage:Listener','%s',err.message); end
                end
            end
        end
    end
    methods (Static)
        function s=initialState()
            % Also serves as the complete snapshot schema for transport authors.
            s=struct('Position',[NaN NaN],'TargetPosition',[NaN NaN], ...
                'ZeroOffset',[0 0],'ConnectionState','Disconnected','MotionState','Unknown', ...
                'MotionSource','Unknown','PositionValid',false,'PositionSource','Unknown', ...
                'CoordinateReferenceID','','LastSampleTime',NaN,'LastHardwareContact',NaN, ...
                'LastHeartbeat',-Inf,'ActiveMoveID','','LastMoveResult',[], ...
                'SessionID','','SequenceNumber',-1,'ControlGeneration',0,'LimitState',struct('Valid',false), ...
                'LastError',[],'ActiveFaults',[],'HardwareInfo',struct(), ...
                'Settings',struct('PositionStaleTimeout_s',1,'HeartbeatTimeout_s',3), ...
                'SettingsRevision',0,'SettingsValid',false,'Settled',false);
        end
    end
    methods (Static, Access = private)
        function value=xy(value)
            validateattributes(value,{'numeric'},{'real','vector','numel',2,'finite'});
            value=reshape(double(value),1,2);
        end
        function yes=isMove(type), yes=ismember(type,{'moveTo','moveBy','jog'}); end
    end
end
