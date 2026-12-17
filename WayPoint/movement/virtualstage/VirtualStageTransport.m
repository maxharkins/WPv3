classdef VirtualStageTransport < handle
    % Nonblocking loopback TCP JSON transport; owns its VirtualStage instance.
    properties (SetAccess = private)
        Stage
        Port
    end
    properties (Access = private)
        Token
        Channel = []
        Outgoing = {}
        WriteBuffer = []
        Incoming = uint8([])
        Epoch
        LastSyncSent = -Inf
        LastSyncReceived = -Inf
        LastSyncRTT = NaN
        LastResponse = struct()
        LastFailure = struct()
        NextConnect = 0
        SyncNonce = ''
        SyncStarted = 0
        NextSync = 0
        ConnectStarted = 0
        Closed = false
        Pumping = false
        HandshakeReady = false
        ConnectCommandID = ''
    end
    methods
        function obj=VirtualStageTransport(port,token,varargin)
            validateattributes(port,{'numeric'},{'scalar','integer','>=',1,'<=',65535});
            validateattributes(token,{'char'},{'row'});
            if numel(token)<16, error('VirtualStage:Token','Token must have at least 16 characters.'); end
            obj.Port=port; obj.Token=token; obj.Epoch=tic;
            obj.Stage=VirtualStage(@(e) obj.send(e),'PumpFcn',@() obj.pump(),'DiagnosticsFcn',@() obj.diagnostics(),varargin{:});
        end
        function delete(obj)
            obj.Closed=true;
            obj.closeSocket();
            if ~isempty(obj.Stage) && isvalid(obj.Stage), delete(obj.Stage); end
        end
        function d=diagnostics(obj,includeFailure)
            if nargin<2, includeFailure=true; end
            now=toc(obj.Epoch);
            pendingAge=0;
            if ~isempty(obj.SyncNonce), pendingAge=now-obj.SyncStarted; end
            d=struct('Clock','seconds since transport creation','Now_s',now, ...
                'LastSyncRequest_s',obj.LastSyncSent,'LastSyncResponse_s',obj.LastSyncReceived, ...
                'LastSyncResponseAge_s',now-obj.LastSyncReceived,'LastSyncRTT_s',obj.LastSyncRTT, ...
                'PendingSyncAge_s',pendingAge,'SyncTimeout_s',1, ...
                'ConnectTimeout_s',2,'HandshakeTimeout_s',5, ...
                'HandshakeReady',obj.HandshakeReady,'QueuedMessages',numel(obj.Outgoing), ...
                'BufferedInputBytes',numel(obj.Incoming),'LastResponse',obj.LastResponse);
            if includeFailure, d.LastFailure=obj.LastFailure; end
        end
        function pump(obj)
            if obj.Closed || obj.Pumping, return; end
            obj.Pumping=true;
            cleanup=onCleanup(@() obj.endPump());
            now=toc(obj.Epoch);
            try
                if strcmp(obj.Stage.ConnectionState,'Reconnecting') && now>=obj.NextConnect
                    obj.NextConnect=now+1;
                    obj.Stage.connect();
                end
                if isempty(obj.Channel)
                    if now<obj.NextConnect, return; end
                    if isempty(obj.Outgoing)
                        if ~strcmp(obj.Stage.ConnectionState,'Reconnecting'), return; end
                        obj.Stage.connect();
                    end
                    obj.Channel=java.nio.channels.SocketChannel.open();
                    obj.Channel.configureBlocking(false);
                    obj.Channel.connect(java.net.InetSocketAddress('127.0.0.1',obj.Port));
                    obj.ConnectStarted=now;
                end
                if ~obj.Channel.isConnected()
                    if ~obj.Channel.finishConnect()
                        if now-obj.ConnectStarted>2, error('VirtualStage:ConnectTimeout','XY TCP connect check failed at VirtualStageTransport.pump: elapsed %.3f s > timeout 2.000 s.',now-obj.ConnectStarted); end
                        return;
                    end
                end
                % Pull responses are bounded by their own measured round trip.
                % A previous heartbeat RTT cannot bound a delayed pushed snapshot.
                if isempty(obj.SyncNonce) && now>=obj.NextSync
                    obj.SyncNonce=char(java.util.UUID.randomUUID());
                    obj.SyncStarted=now; obj.LastSyncSent=now;
                    obj.Outgoing{end+1}=struct('Type','Sync','Nonce',obj.SyncNonce,'ClientID',obj.Stage.ClientID);
                end
                for k=1:128
                    if isempty(obj.WriteBuffer)
                        if isempty(obj.Outgoing), break; end
                        message=obj.Outgoing{1}; obj.Outgoing(1)=[];
                        bytes=unicode2native([jsonencode(struct('Token',obj.Token,'Message',message)) newline],'UTF-8');
                        obj.WriteBuffer=java.nio.ByteBuffer.wrap(typecast(uint8(bytes),'int8'));
                    end
                    obj.Channel.write(obj.WriteBuffer);
                    if obj.WriteBuffer.hasRemaining(), break; end
                    obj.WriteBuffer=[];
                end
                buffer=java.nio.ByteBuffer.allocate(65536);
                for k=1:64
                    buffer.clear(); count=obj.Channel.read(buffer);
                    if count<0, error('VirtualStage:EOF','Worker disconnected.'); end
                    if count==0, break; end
                    bytes=typecast(buffer.array(),'uint8');
                    obj.Incoming=[obj.Incoming reshape(bytes(1:count),1,[])];
                    if numel(obj.Incoming)>4*1024*1024, error('VirtualStage:Frame','Worker frame too large.'); end
                end
                while isvalid(obj)
                    ending=find(obj.Incoming==10,1);
                    if isempty(ending), break; end
                    packet=jsondecode(native2unicode(obj.Incoming(1:ending-1),'UTF-8'));
                    obj.Incoming(1:ending)=[];
                    if ~strcmp(packet.Type,'Sync') || ~strcmp(packet.Nonce,obj.SyncNonce)
                        error('VirtualStage:Protocol','Unexpected synchronization response.');
                    end
                    elapsed=toc(obj.Epoch)-obj.SyncStarted;
                    obj.LastSyncReceived=toc(obj.Epoch); obj.LastSyncRTT=elapsed;
                    obj.LastResponse=struct('Type',packet.Type,'Nonce',packet.Nonce, ...
                        'MessageCount',numel(packet.Messages));
                    obj.SyncNonce=''; obj.NextSync=toc(obj.Epoch)+0.05;
                    % A buffered response is old data, not a broken socket.
                    % Include its age below; the next Sync obtains fresh data.
                    messages=packet.Messages;
                    if ~iscell(messages), messages=num2cell(messages); end
                    for j=1:numel(messages)
                        if ~isvalid(obj), return; end
                        m=messages{j};
                        if isfield(m,'State')
                            obj.LastResponse.MotionState=m.State.MotionState;
                            obj.LastResponse.Position=m.State.Position;
                            obj.LastResponse.TargetPosition=m.State.TargetPosition;
                            obj.LastResponse.SampleAge_s=m.SampleAge_s;
                            obj.LastResponse.SessionID=m.SessionID;
                        end
                        if isfield(m,'State')
                            if isempty(m.SampleAge_s), m.SampleAge_s=Inf; end
                            m.TransportDelayBound_s=elapsed;
                            m.State.Position=obj.restoreXY(m.State.Position);
                            m.State.TargetPosition=obj.restoreXY(m.State.TargetPosition);
                        end
                        if strcmp(m.Type,'Handshake')
                            if ~strcmp(m.CommandID,obj.ConnectCommandID), continue; end
                            if isfield(m,'OwnerClientID') && ~strcmp(m.OwnerClientID,obj.Stage.ClientID)
                                error('VirtualStage:OwnershipLost','XY handshake did not grant ownership to this client.');
                            end
                            obj.Stage.receive(m);
                            if ~isvalid(obj), return; end
                            obj.HandshakeReady=true;
                        elseif obj.HandshakeReady || (strcmp(m.Type,'Result') && strcmp(m.CommandID,obj.ConnectCommandID))
                            if strcmp(m.Type,'Snapshot') && obj.HandshakeReady && ...
                                    isfield(m,'OwnerClientID') && ~strcmp(m.OwnerClientID,obj.Stage.ClientID)
                                error('VirtualStage:OwnershipLost','XY worker control lease expired or belongs to another client.');
                            end
                            % Ordinary snapshots cannot restore readiness before
                            % the controlling-client lease has been reacquired.
                            observedResult=false;
                            if strcmp(m.Type,'Result')
                                observedResult=~isempty(obj.Stage.getResult(m.CommandID));
                            end
                            obj.Stage.receive(m);
                            if ~isvalid(obj), return; end
                            if strcmp(m.Type,'Result') && ~observedResult && isfield(m,'Result') && ...
                                    any(strcmp(m.Result.Code,{'NotOwner','ClientLeaseExpired'}))
                                error('VirtualStage:OwnershipLost','XY worker rejected control ownership; reacquiring a handshake without replaying the move.');
                            end
                        end
                    end
                end
                if ~isvalid(obj), return; end
                if ~isempty(obj.SyncNonce) && toc(obj.Epoch)-obj.SyncStarted>1
                    % Check only after draining the socket. A long MATLAB/NI
                    % call may have delayed receipt of an existing response.
                    error('VirtualStage:SyncTimeout','XY TCP sync response check failed at VirtualStageTransport.pump: elapsed %.3f s > timeout 1.000 s; last response age %.3f s; last RTT %.3f s.',toc(obj.Epoch)-obj.SyncStarted,toc(obj.Epoch)-obj.LastSyncReceived,obj.LastSyncRTT);
                end
                if strcmp(obj.Stage.ConnectionState,'Connecting') && now-obj.ConnectStarted>5
                    error('VirtualStage:HandshakeTimeout','XY handshake check failed at VirtualStageTransport.pump: elapsed %.3f s > timeout 5.000 s.',now-obj.ConnectStarted);
                end
            catch err
                if ~isvalid(obj), return; end
                obj.LastFailure=struct('Identifier',err.identifier,'Message',err.message, ...
                    'At_s',toc(obj.Epoch),'Transport',obj.diagnostics(false));
                obj.closeSocket(); obj.NextConnect=toc(obj.Epoch)+0.5;
                obj.Stage.transportLost(err.message);
            end
        end
    end
    methods (Access = private)
        function send(obj,e)
            if obj.Closed, error('VirtualStage:TransportClosed','Transport has been deleted.'); end
            if numel(obj.Outgoing)>512, error('VirtualStage:Backpressure','Transport queue is full.'); end
            if isfield(e,'CommandType') && strcmp(e.CommandType,'connect')
                obj.HandshakeReady=false; obj.ConnectStarted=toc(obj.Epoch);
                obj.ConnectCommandID=e.CommandID;
            end
            obj.Outgoing{end+1}=e;
        end
        function endPump(obj)
            if isvalid(obj), obj.Pumping=false; end
        end
        function closeSocket(obj)
            if ~isempty(obj.Channel)
                try
                    obj.Channel.close();
                catch
                    % Closing an already failed socket is best effort.
                end
            end
            obj.Channel=[]; obj.Outgoing={}; obj.WriteBuffer=[];
            obj.Incoming=uint8([]); obj.SyncNonce=''; obj.HandshakeReady=false;
        end
    end
    methods (Static, Access = private)
        function value=restoreXY(value)
            if isempty(value), value=[NaN NaN]; end
            value=reshape(value,1,[]);
        end
    end
end
