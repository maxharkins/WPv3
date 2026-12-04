classdef WPStageClient < handle
    % Persistent localhost connection. Receive paths cache data only: no plots.
    properties (SetAccess = private)
        Latest = struct()
        RequestedTarget = [NaN NaN]
        LastFault = 'Stage service not connected'
        CompletionCount = 0
        LastReceiveInterval_ms = NaN
        TelemetryRecoveryCount = 0
        LastRecoveryReason = ''
    end
    properties (Access = private)
        Socket = []
        Stream = []
        ReceiveTimer = []
        MaintenanceTimer = []
        Host
        Port
        Session = ''
        RequestCounter = 0
        Results
        Buffer = ''
        Clock
        LastStateAt = -Inf
        LastSequence = -1
        LastConnectAttempt = -Inf
        LastPing = -Inf
        LastReceive = NaN
        ClockOffset = Inf
        LastReceiptAt = -Inf
        WriteQueue = {}
        WritePending = []
        WriteStartedAt = -Inf
        FlushingWrites = false
        JogQueue = {}
        JogId = ''
        JogDispatching = false
        Pumping = false
        Deleting = false
        PendingMove = ''
    end
    methods
        function obj = WPStageClient(host, port)
            if nargin < 1, host = '127.0.0.1'; end
            if nargin < 2, port = 49305; end
            if ~strcmp(host, '127.0.0.1')
                error('WPStage:LocalhostOnly', 'Stage connections must use 127.0.0.1.');
            end
            obj.Host = host; obj.Port = port; obj.Clock = tic;
            obj.Results = containers.Map('KeyType', 'char', 'ValueType', 'any');
            obj.connect();
            obj.ReceiveTimer = timer('ExecutionMode','fixedSpacing', ...
                'Period',0.05,'StartDelay',0.5,'BusyMode','drop', ...
                'Name','WP stage receive','TimerFcn',{@wpStageClientTick,obj,'receive'});
            obj.MaintenanceTimer = timer('ExecutionMode', 'fixedSpacing', ...
                'Period', 0.5, 'StartDelay',0.5,'BusyMode', 'drop', 'Name', 'WP stage connection', ...
                'TimerFcn', {@wpStageClientTick,obj,'maintenance'});
            start(obj.MaintenanceTimer);
            start(obj.ReceiveTimer);
        end
        function delete(obj)
            obj.Deleting = true;
            if ~isempty(obj.ReceiveTimer) && isvalid(obj.ReceiveTimer)
                stop(obj.ReceiveTimer); delete(obj.ReceiveTimer);
            end
            if ~isempty(obj.MaintenanceTimer) && isvalid(obj.MaintenanceTimer)
                stop(obj.MaintenanceTimer); delete(obj.MaintenanceTimer);
            end
            obj.drop('Stage client closed');
        end
        function serviceTick(obj,kind)
            if obj.Deleting, return; end
            if strcmp(kind,'receive'), obj.ioTick(); else, obj.maintenance(); end
        end
        function [tf,state] = isFresh(obj,maxAgeMs,trace)
            if nargin < 2, maxAgeMs = 500; end % Strict default for control/scan gating.
            % Return the same value snapshot whose freshness was evaluated.
            % Avoid chained handle/struct reads across successive checks.
            if nargin>=3,trace('stage_fresh_socket_read_begin');end
            hasSocket=~isempty(obj.Socket);
            if nargin>=3,trace('stage_fresh_snapshot_read_begin');end
            state=obj.Latest;
            tf=false;
            if ~hasSocket||isempty(fieldnames(state)),return;end
            if nargin>=3,trace('stage_fresh_state_clock_read_begin');end
            clock=obj.Clock;
            if nargin>=3,trace('stage_fresh_state_timestamp_read_begin');end
            stateAt=obj.LastStateAt;
            if toc(clock)-stateAt>=maxAgeMs/1000,return;end
            if nargin>=3,trace('stage_fresh_connected_read_begin');end
            if ~state.connected,return;end
            if nargin>=3,trace('stage_fresh_valid_read_begin');end
            if ~state.valid,return;end
            if nargin>=3,trace('stage_fresh_position_age_read_begin');end
            positionAge=state.position_age_ms;
            if nargin>=3,trace('stage_fresh_status_age_read_begin');end
            statusAge=state.status_age_ms;
            tf=1000*(toc(clock)-stateAt)+max(positionAge,statusAge)<maxAgeMs;
            if nargin>=3,trace('stage_fresh_age_check_return');end
        end
        function tf = isConnected(obj)
            tf = ~isempty(obj.Socket) && obj.Socket.Connected;
        end
        function id = moveAbsolute(obj, xy, settleMs, trace)
            if nargin < 3, settleMs = 100; end
            if nargin < 4, trace = @(~)[]; end
            trace('stage_absolute_enter');
            id = obj.move('ABS', xy, settleMs, trace);
            trace('stage_absolute_return');
        end
        function id = moveRelative(obj, xy, settleMs)
            if nargin < 3, settleMs = 100; end
            id = obj.move('REL', xy, settleMs);
        end
        function id = stop(obj)
            % Stop can be sent with stale telemetry if TCP/session still exists.
            obj.JogQueue={}; obj.JogId='';
            id = obj.send('STOP');
        end
        function queueJog(obj,xy,settleMs)
            validateattributes(xy,{'numeric'},{'real','finite','numel',2});
            validateattributes(settleMs,{'numeric'},{'scalar','finite','>=',0,'<=',10000});
            obj.pump();
            if ~obj.isFresh() || ~obj.Latest.motion_enabled
                error('WPStage:NotReady','Fresh stage telemetry and enabled motion are required for manual movement.');
            end
            % Latest intent wins. Never accumulate a backlog of manual travel.
            obj.JogQueue={struct('xy',xy,'settle',settleMs,'at',toc(obj.Clock))};
            obj.dispatchJog();
        end
        function r = result(obj, id)
            id = char(id);
            if isKey(obj.Results,id), r = obj.Results(id);
            else, r = struct('phase','unknown','detail','No result for this request'); end
        end
        function state = waitForMove(obj, id, timeoutS, cancelFcn)
            % Wait at a scan boundary, never inside finite acquisition.
            % Event processing does not depend on the display timer.
            if nargin < 3, timeoutS = 35; end
            if nargin < 4, cancelFcn = @()false; end
            started = tic; id = char(id);
            while toc(started) < timeoutS
                obj.pump();
                r = obj.result(id);
                if isfield(r,'session') && ~strcmp(r.session,obj.Session)
                    error('WPStage:SessionChanged','Controller session changed; this move cannot authorize acquisition.');
                end
                if any(strcmp(r.phase, {'rejected','stopped','failed','unknown'}))
                    error('WPStage:MoveFailed', 'Stage move %s: %s (%s)', id, r.phase, r.detail);
                end
                if strcmp(r.phase,'completed') && obj.isFresh() && ...
                        obj.Latest.service_ms >= r.service_ms && ...
                        isempty(obj.Latest.active_id) && strcmp(obj.Latest.completed_id,id) && ...
                        isequal(obj.Latest.moving,false)
                    if numel(obj.Latest.target_xy_um) ~= 2 || ...
                            any(abs(obj.Latest.reported_xy_um(:)-obj.Latest.target_xy_um(:)) > 2)
                        error('WPStage:PositionChanged', 'Stage moved after completion; scan will not advance.');
                    end
                    state = obj.Latest; return;
                end
                if cancelFcn()
                    try obj.stop(); catch, end
                    error('WPStage:Cancelled','Stage wait cancelled; stop requested.');
                end
                obj.maintenance(); pause(0.005);
            end
            try obj.stop(); catch, end
            error('WPStage:Timeout','Stage completion timeout; outcome unknown.');
        end
        function state=waitForFresh(obj,timeoutS,cancelled)
            if nargin<2,timeoutS=10;end
            if nargin<3,cancelled=@()false;end
            started=tic;recovering=false;
            while true
                obj.maintenance();obj.pump();
                if obj.isFresh(),state=obj.Latest;return;end
                if ~recovering
                    recovering=true;obj.TelemetryRecoveryCount=obj.TelemetryRecoveryCount+1;
                    obj.LastRecoveryReason=sprintf('Waiting for fresh telemetry: %s',obj.LastFault);
                    fprintf('[WP stage] %s\n',obj.LastRecoveryReason);
                end
                if cancelled(),error('WPStage:Cancelled','Cancelled while waiting for stage telemetry.');end
                if toc(started)>timeoutS,error('WPStage:Stale','Stage telemetry did not recover within %g seconds: %s',timeoutS,obj.LastFault);end
                pause(.02);
            end
        end
        function state=assertReady(obj,trace)
            if nargin < 2, trace = @(~)[]; end
            trace('stage_ready_pump_begin');
            obj.pump(trace);
            trace('stage_ready_freshness_check_begin');
            [fresh,state]=obj.isFresh(500,trace);
            if ~fresh
                error('WPStage:Stale','Stage telemetry is stale. No move was sent.');
            end
            trace('stage_ready_moving_check_begin');
            if ~isequal(state.moving,false)
                error('WPStage:NotReady','Stage is busy or telemetry is stale. Wait for the current move to finish and try again.');
            end
            trace('stage_ready_pending_move_check_begin');
            if ~isempty(obj.PendingMove) || (~obj.JogDispatching && ~isempty(obj.JogQueue))
                error('WPStage:NotReady','Stage is busy or telemetry is stale. Wait for the current move to finish and try again.');
            end
            trace('stage_ready_limit_check_begin');
            limits=state.limit_bits;
            if ~isempty(limits) && limits ~= 0
                error('WPStage:Limit','A stage hardware limit is active.');
            end
            trace('stage_ready_return');
        end
        function pump(obj,trace)
            if obj.Pumping || isempty(obj.Socket) || obj.Deleting, return; end
            obj.Pumping = true;
            guard = onCleanup(@()obj.finishPump());
            try
                if nargin>=2,trace('stage_pump_flush_begin');end
                obj.flushWrites();
                if nargin>=2,trace('stage_pump_socket_available_begin');end
                available = double(obj.Socket.Available);
                if available == 0
                    if nargin>=2,trace('stage_pump_socket_poll_begin');end
                    if obj.Socket.Client.Poll(0,System.Net.Sockets.SelectMode.SelectRead) && ...
                            obj.Socket.Available == 0
                        error('WPStage:Disconnected','Stage service closed the connection');
                    end
                    return;
                end
                if available > 262144, error('WPStage:Backlog','TCP receive backlog exceeded limit'); end
                if nargin>=2,trace('stage_pump_receive_begin');end
                managedBytes = NET.createArray('System.Byte',available);
                count = obj.Stream.Read(managedBytes,0,available);
                if nargin>=2,trace('stage_pump_receive_return');end
                if count == 0, error('WPStage:Disconnected','Stage service closed the connection'); end
                bytes = uint8(managedBytes);
                bytes = bytes(1:count);
                obj.Buffer = [obj.Buffer char(bytes(:).')];
                if numel(obj.Buffer) > 262144, error('WPStage:Frame','TCP frame buffer exceeded limit'); end
                ends = find(obj.Buffer == newline);
                if isempty(ends), return; end
                consumed = ends(end);
                frames = strsplit(obj.Buffer(1:consumed), newline);
                obj.Buffer = obj.Buffer(consumed+1:end);
                for k = 1:numel(frames)
                    if isempty(frames{k}), continue; end
                    if nargin>=2,trace('stage_pump_decode_begin');end
                    message = jsondecode(frames{k});
                    if nargin>=2,trace('stage_pump_apply_frame_begin');end
                    if message.v ~= 1, error('WPStage:Version','Unsupported stage protocol'); end
                    if strcmp(message.type,'state')
                        obj.receiveState(message);
                    elseif strcmp(message.type,'event')
                        obj.receiveEvent(message);
                    else
                        error('WPStage:Protocol','Unexpected stage message');
                    end
                end
                if ~isempty(obj.Session) && obj.LastSequence >= 0
                    if nargin>=2,trace('stage_pump_ack_begin');end
                    obj.send(sprintf('ACK %.0f',obj.LastSequence));
                end
                nowS = toc(obj.Clock);
                obj.LastReceiptAt = nowS;
                if isfinite(obj.LastReceive), obj.LastReceiveInterval_ms = 1000*(nowS-obj.LastReceive); end
                obj.LastReceive = nowS;
            catch ME
                obj.drop(ME.message);
            end
        end
    end
    methods (Access = private)
        function ioTick(obj)
            if ~obj.Deleting, obj.pump(); obj.dispatchJog(); end
        end
        function dispatchJog(obj)
            if obj.JogDispatching || isempty(obj.JogQueue), return; end
            if toc(obj.Clock)-obj.JogQueue{1}.at>0.5
                obj.JogQueue={};obj.LastFault='Expired manual jog discarded';return;
            end
            if ~isempty(obj.JogId)
                r=obj.result(obj.JogId);
                if any(strcmp(r.phase,{'unknown','failed','rejected','stopped'}))
                    obj.JogQueue={}; obj.JogId=''; return;
                end
                if ~strcmp(r.phase,'completed') || ~obj.isFresh() || ...
                        ~strcmp(obj.Latest.completed_id,obj.JogId), return; end
            end
            if ~obj.isFresh() || ~isempty(obj.PendingMove) || ...
                    ~isempty(obj.Latest.active_id) || ~isequal(obj.Latest.moving,false), return; end
            jog=obj.JogQueue{1}; obj.JogQueue(1)=[];
            obj.JogDispatching=true;
            try
                obj.JogId=obj.moveRelative(jog.xy,jog.settle);
            catch ME
                obj.JogQueue={};obj.JogId='';obj.LastFault=ME.message;
            end
            obj.JogDispatching=false;
        end
        function finishPump(obj), obj.Pumping = false; end
        function connect(obj)
            if obj.Deleting || toc(obj.Clock)-obj.LastConnectAttempt < 1, return; end
            obj.LastConnectAttempt = toc(obj.Clock);
            try
                % Native managed socket operations do not enter MATLAB's
                % asyncIO OutputStream/drain callback pump while graphics load.
                obj.Socket = System.Net.Sockets.TcpClient();
                attempt = obj.Socket.BeginConnect(obj.Host,obj.Port,[],[]);
                completed = attempt.AsyncWaitHandle.WaitOne(200);
                if ~completed, error('WPStage:ConnectTimeout','Local stage service connection timed out'); end
                obj.Socket.EndConnect(attempt);
                attempt.AsyncWaitHandle.Close();
                obj.Socket.NoDelay = true;
                obj.Stream = obj.Socket.GetStream();
                obj.Stream.ReadTimeout = 1;
                obj.Stream.WriteTimeout = 200;
                obj.Buffer = ''; obj.LastPing = -Inf;
                obj.LastReceiptAt = toc(obj.Clock);
            catch ME
                obj.drop(ME.message);
            end
        end
        function maintenance(obj)
            if obj.Deleting, return; end
            if isempty(obj.Socket), obj.connect(); return; end
            obj.pump();
            if isempty(obj.Socket), return; end
            if ~isempty(obj.Session) && toc(obj.Clock)-obj.LastPing >= 0.5
                try obj.send('PING'); obj.LastPing = toc(obj.Clock); catch, end
            end
            % Receipt age measures a dead connection. Position age measures
            % stale data. An old buffered state must get ACKed and replaced
            % before deciding a resumed connection is dead.
            if toc(obj.Clock)-obj.LastReceiptAt > 2
                obj.drop('Stage service heartbeat timed out');
            end
        end
        function id = move(obj, mode, xy, settleMs, trace)
            if nargin < 5, trace = @(~)[]; end
            trace('stage_move_validate_begin');
            validateattributes(xy,{'numeric'},{'real','finite','numel',2});
            validateattributes(settleMs,{'numeric'},{'scalar','real','finite','>=',0,'<=',10000});
            state=obj.assertReady(trace);
            trace('stage_move_enabled_check_begin');
            if ~state.motion_enabled
                error('WPStage:ReadOnly','Service is read-only or controller configuration is unverified.');
            end
            trace('stage_move_store_target_begin');
            if strcmp(mode,'ABS'), obj.RequestedTarget = double(xy(:).');
            else
                position=state.reported_xy_um;
                obj.RequestedTarget = position(:).' + double(xy(:).');
            end
            trace('stage_move_format_command_begin');
            id = obj.send(sprintf('MOVE %s %.12g %.12g %.12g',mode,xy(1),xy(2),settleMs),trace);
        end
        function id = send(obj, operation, trace)
            if nargin>=3,trace('stage_send_allocate_and_enqueue_begin');end
            if isempty(obj.Socket) || isempty(obj.Session)
                error('WPStage:Disconnected','No established stage service session.');
            end
            try
                if numel(obj.WriteQueue) >= 16
                    error('WPStage:WriteBacklog','Stage socket write backlog exceeded limit');
                end
                % A trace can yield to a timer that sends an ACK or PING.
                % Keep ID allocation and the FIFO append together.
                obj.RequestCounter = obj.RequestCounter + 1;
                id = sprintf('%.0f',obj.RequestCounter);
                obj.WriteQueue{end+1}=uint8(sprintf('WP1 %s %s %s\n',obj.Session,id,operation));
                % Enqueue before touching the results map: callbacks serviced
                % by handle/.NET operations must not enqueue a newer ID first.
                if startsWith(operation,'MOVE ') || strcmp(operation,'STOP')
                    if startsWith(operation,'MOVE '), obj.PendingMove = id; end
                    obj.Results(id) = struct('phase','sent','detail','','service_ms',NaN,'session',obj.Session);
                end
                if nargin>=3
                    trace('stage_send_flush_begin');
                    obj.flushWrites(trace);
                    trace('stage_send_flush_return');
                else
                    obj.flushWrites();
                end
            catch ME
                obj.drop(ME.message); rethrow(ME);
            end
        end
        function flushWrites(obj,trace)
            % Exactly one asynchronous write at a time: IDs and bytes cannot
            % overtake each other. No MATLAB callback is used on .NET threads.
            if isempty(obj.Stream)||obj.FlushingWrites, return; end
            obj.FlushingWrites=true;
            guard=onCleanup(@()obj.finishFlushWrites());
            if ~isempty(obj.WritePending)
                if nargin>=2,trace('stage_write_pending_check_begin');end
                if ~obj.WritePending.IsCompleted
                    if toc(obj.Clock)-obj.WriteStartedAt > 0.5
                        error('WPStage:WriteTimeout','Stage socket write timed out; outcome unknown');
                    end
                    return;
                end
                if nargin>=2,trace('stage_write_end_previous_begin');end
                obj.Stream.EndWrite(obj.WritePending);
                obj.WritePending=[];
            end
            if isempty(obj.WriteQueue), return; end
            if nargin>=2,trace('stage_write_socket_begin');end
            if isempty(obj.WriteQueue)||isempty(obj.Stream),return;end
            bytes=obj.WriteQueue{1}; obj.WriteQueue(1)=[];
            obj.WritePending=obj.Stream.BeginWrite(bytes,0,numel(bytes),[],[]);
            obj.WriteStartedAt=toc(obj.Clock);
            if nargin>=2,trace('stage_write_socket_return');end
        end
        function finishFlushWrites(obj),obj.FlushingWrites=false;end
        function receiveState(obj, s)
            if ~strcmp(obj.Session,s.session)
                obj.invalidatePending('Controller session changed; move outcome unknown');
                obj.Session = s.session; obj.LastSequence = -1; obj.ClockOffset = Inf;
            end
            if s.sequence <= obj.LastSequence, return; end
            obj.LastSequence = s.sequence; obj.Latest = s;
            receivedAt = toc(obj.Clock);
            obj.ClockOffset = min(obj.ClockOffset,receivedAt-s.service_ms/1000);
            obj.LastStateAt = s.service_ms/1000+obj.ClockOffset;
            obj.LastFault = s.error;
        end
        function receiveEvent(obj, e)
            if ~strcmp(e.session,obj.Session), return; end
            if strcmp(e.id,'0'), obj.LastFault = e.detail; return; end
            if ~isKey(obj.Results,e.id), return; end
            obj.Results(e.id) = e;
            if any(strcmp(e.phase,{'completed','rejected','stopped','failed','unknown'}))
                if strcmp(obj.PendingMove,e.id), obj.PendingMove = ''; end
                if strcmp(e.phase,'completed'), obj.CompletionCount = obj.CompletionCount+1;
                else, obj.LastFault = e.detail; end
            end
            keys = obj.Results.keys;
            if numel(keys) > 128
                numbers = cellfun(@str2double,keys); [~, order] = sort(numbers);
                remove(obj.Results,keys(order(1:numel(keys)-128)));
            end
        end
        function invalidatePending(obj, reason)
            obj.JogQueue={}; obj.JogId='';
            if ~isempty(obj.PendingMove)
                obj.Results(obj.PendingMove) = struct('phase','unknown','detail',reason,'service_ms',NaN);
                obj.PendingMove = '';
            end
        end
        function drop(obj, reason)
            obj.LastFault = reason; obj.invalidatePending(reason);
            if ~isempty(obj.Socket)
                try obj.Socket.Close(); catch, end
                obj.Socket = [];
            end
            obj.Stream=[]; obj.WriteQueue={}; obj.WritePending=[];
            obj.LastStateAt = -Inf; obj.Session = ''; obj.LastSequence = -1; obj.Buffer = '';
            if ~isempty(fieldnames(obj.Latest))
                obj.Latest.valid = false; obj.Latest.connected = false; obj.Latest.moving = [];
            end
        end
    end
end
