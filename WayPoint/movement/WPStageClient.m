classdef WPStageClient < handle
    % Persistent localhost connection. Receive paths cache data only: no plots.
    properties (SetAccess = private)
        RequestedTarget = [NaN NaN]
        LastFault = 'Stage service not connected'
        CompletionCount = 0
        LastReceiveInterval_ms = NaN
        TelemetryRecoveryCount = 0
        LastRecoveryReason = ''
    end
    properties (Dependent, SetAccess = private)
        Latest
    end
    properties (Access = private)
        ReceiveTimer = []
        MaintenanceTimer = []
        Transport = []
        Sending = false
        Snapshot = struct('state',struct(),'at',-Inf)
        Host
        Port
        Session = ''
        Results
        Clock
        LastStateAt = -Inf
        LastSequence = -1
        LastConnectAttempt = -Inf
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
            % Close first: a timer deleting itself during stop must never
            % interrupt cleanup and leave the controlling TCP socket open.
            obj.drop('Stage client closed');
            timers={obj.ReceiveTimer,obj.MaintenanceTimer};
            obj.ReceiveTimer=[];obj.MaintenanceTimer=[];
            for k=1:numel(timers)
                t=timers{k};
                if isempty(t)||~isvalid(t),continue;end
                t.TimerFcn='';
                stop(t);
                if isvalid(t),delete(t);end
            end
        end
        function state=get.Latest(obj)
            obj.pump();record=obj.Snapshot;state=record.state;
        end
        function serviceTick(obj,kind)
            if obj.Deleting || obj.Sending, return; end
            if strcmp(kind,'receive'), obj.ioTick(); else, obj.maintenance(); end
        end
        function [tf,state] = isFresh(obj,maxAgeMs,trace)
            if nargin < 2, maxAgeMs = 500; end % Strict default for control/scan gating.
            % Return the same value snapshot whose freshness was evaluated.
            % Avoid chained handle/struct reads across successive checks.
            if nargin>=3,trace('stage_fresh_socket_read_begin');end
            obj.pump();
            hasSocket=obj.isConnected();
            if nargin>=3,trace('stage_fresh_snapshot_read_begin');end
            record=obj.Snapshot;state=record.state;
            tf=false;
            if ~hasSocket||isempty(fieldnames(state)),return;end
            if nargin>=3,trace('stage_fresh_state_clock_read_begin');end
            clock=obj.Clock;
            if nargin>=3,trace('stage_fresh_state_timestamp_read_begin');end
            stateAt=record.at;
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
            tf = ~isempty(obj.Transport) && obj.Transport.Connected;
        end
        function info = connectionInfo(obj)
            obj.pump();name='';
            if ~isempty(obj.Transport)
                transportType=obj.Transport.GetType();name=char(transportType.FullName);
            end
            info=struct('TransportType',name,'Connected',obj.isConnected(), ...
                'LastFault',obj.LastFault,'ReceiveInterval_ms',obj.LastReceiveInterval_ms);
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
            [fresh,state]=obj.controlState(@(~)[]);
            if ~fresh || ~state.motion_enabled
                error('WPStage:NotReady','Fresh stage telemetry and enabled motion are required for manual movement.');
            end
            % Latest intent wins. Never accumulate a backlog of manual travel.
            obj.JogQueue={struct('xy',xy,'settle',settleMs,'at',toc(obj.Clock))};
            obj.dispatchJog();
        end
        function r = result(obj, id)
            obj.pump();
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
                [fresh,state]=obj.isFresh();
                if strcmp(r.phase,'completed') && fresh && ...
                        state.service_ms >= r.service_ms && ...
                        isempty(state.active_id) && strcmp(state.completed_id,id) && ...
                        isequal(state.moving,false)
                    if numel(state.target_xy_um) ~= 2 || ...
                            any(abs(state.reported_xy_um(:)-state.target_xy_um(:)) > 2)
                        error('WPStage:PositionChanged', 'Stage moved after completion; scan will not advance.');
                    end
                    return;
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
                [fresh,state]=obj.isFresh();
                if fresh,return;end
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
            [fresh,state]=obj.controlState(trace);
            if ~fresh
                error('WPStage:Stale','Stage telemetry is stale. No move was sent. %s',obj.freshnessDetail(state));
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
            if obj.Pumping || obj.Sending || isempty(obj.Transport) || obj.Deleting,return;end
            obj.Pumping=true;guard=onCleanup(@()obj.finishPump()); %#ok<NASGU>
            try
                if nargin>=2,trace('stage_pump_receive_begin');end
                batch=obj.Transport.Capture();
                frame=batch.State;
                if ~isempty(frame) && (frame.Sequence>obj.LastSequence || ~strcmp(char(frame.Session),obj.Session))
                    if nargin>=2,trace('stage_pump_decode_begin');end
                    state=jsondecode(char(frame.Json));
                    if nargin>=2,trace('stage_pump_apply_frame_begin');end
                    obj.receiveState(state,double(frame.AgeMs));
                    obj.LastReceiveInterval_ms=double(frame.ReceiveIntervalMs);
                end
                events=batch.Events;
                for k=1:events.Length
                    obj.receiveEvent(jsondecode(char(events(k))));
                end
                if ~batch.Connected
                    reason=char(batch.Fault);
                    if isempty(reason),reason='Stage transport disconnected';end
                    obj.drop(reason);
                end
            catch ME
                obj.drop(ME.message);
            end
        end
    end

    methods (Access = private)
        function [fresh,state]=controlState(obj,trace)
            % Reads the independently maintained snapshot. No catch-up wait.
            obj.pump(trace);
            trace('stage_ready_freshness_check_begin');
            [fresh,state]=obj.isFresh(500,trace);
        end
        function detail=freshnessDetail(obj,state)
            detail=sprintf('Connection: %d; state age: %.0f ms. %s', ...
                obj.isConnected(),1000*(toc(obj.Clock)-obj.LastStateAt),obj.LastFault);
            if isfield(state,'position_age_ms') && isfield(state,'status_age_ms')
                detail=sprintf('%s Reported position/status ages: %s/%s ms.', ...
                    detail,mat2str(state.position_age_ms),mat2str(state.status_age_ms));
            end
        end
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
            if obj.Deleting || toc(obj.Clock)-obj.LastConnectAttempt<1,return;end
            obj.LastConnectAttempt=toc(obj.Clock);
            try
                wpLoadStageTransport();
                obj.Transport=WayPointTransportV2.StageTransportClient(obj.Host,int32(obj.Port));
            catch ME
                obj.drop(ME.message);
            end
        end
        function maintenance(obj)
            if obj.Deleting || obj.Pumping || obj.Sending,return;end
            if isempty(obj.Transport),obj.connect();else,obj.pump();end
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
            if isempty(obj.Transport) || isempty(obj.Session)
                error('WPStage:Disconnected','No established stage service session.');
            end
            if obj.Sending,error('WPStage:ReentrantSend','Stage command submission is already in progress.');end
            obj.Sending=true;guard=onCleanup(@()obj.finishSend()); %#ok<NASGU>
            try
                % Native transport allocates IDs and serializes commands,
                % ACKs and heartbeats under one lock. No MATLAB socket I/O.
                id=char(obj.Transport.Send(operation,obj.Session));
                if startsWith(operation,'MOVE ') || strcmp(operation,'STOP')
                    if startsWith(operation,'MOVE '),obj.PendingMove=id;end
                    obj.Results(id)=struct('phase','sent','detail','','service_ms',NaN,'session',obj.Session);
                end
            catch ME
                obj.drop(ME.message);rethrow(ME);
            end
            clear guard;
            if nargin>=3,trace('stage_send_enqueue_return');end
        end
        function finishSend(obj),obj.Sending=false;end
        function receiveState(obj,s,ageMs)
            if ~strcmp(obj.Session,s.session)
                obj.invalidatePending('Controller session changed; move outcome unknown');
                obj.Session=s.session;obj.LastSequence=-1;
            end
            if s.sequence<=obj.LastSequence,return;end
            obj.LastSequence=s.sequence;
            stateAt=toc(obj.Clock)-ageMs/1000;
            obj.Snapshot=struct('state',s,'at',stateAt);
            obj.LastStateAt=stateAt;obj.LastFault=s.error;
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
            obj.LastFault=reason;obj.invalidatePending(reason);
            transport=obj.Transport;obj.Transport=[];
            if ~isempty(transport)
                try transport.Dispose();catch,end
            end
            obj.LastStateAt=-Inf;obj.Session='';obj.LastSequence=-1;
            record=obj.Snapshot;state=record.state;
            if ~isempty(fieldnames(state))
                state.valid=false;state.connected=false;state.moving=[];
            end
            obj.Snapshot=struct('state',state,'at',-Inf);
        end

    end
end
