classdef WPScanControllerClient < handle
    % Async, reconnectable client. Lost commands are never resent automatically.
    properties (SetAccess=private)
        Snapshot=struct()
        LastError=''
        Connected=false
        Pending=false
    end
    properties (Access=private)
        Socket=[]
        Poll=[]
        Port
        Closing=false
        ExpectedMode='simulation'
        Outstanding=0
        PendingSequence=[]
        Requested=[]
    end
    events
        StateChanged
    end
    methods
        function obj=WPScanControllerClient(port,expectedMode)
            if nargin>=2
                obj.ExpectedMode=validatestring(expectedMode,{'simulation','hardware'});
            end
            obj.Port=port;
            obj.Poll=timer('ExecutionMode','fixedSpacing','Period',.2,'BusyMode','drop', ...
                'TimerFcn',@(~,~)obj.poll());
            obj.connect();
            start(obj.Poll);
        end
        function connect(obj)
            obj.closeSocket();
            try
                obj.Socket=tcpclient('127.0.0.1',obj.Port,'Timeout',1,'ConnectTimeout',1);
                configureTerminator(obj.Socket,'LF');
                configureCallback(obj.Socket,'terminator',@(~,~)obj.receive());
                obj.send(struct('v',1,'op','attach'));
            catch err
                obj.fail(err.message);
            end
        end
        function startJob(obj,file)
            obj.command('start',struct('job',char(file)));
        end
        function pause(obj), obj.command('pause',struct('run',obj.run())); end
        function resume(obj), obj.command('resume',struct('run',obj.run())); end
        function cancel(obj), obj.command('cancel',struct('run',obj.run())); end
        function delete(obj)
            if obj.Closing, return; end
            obj.Closing=true;
            if ~isempty(obj.Poll) && isvalid(obj.Poll), stop(obj.Poll); delete(obj.Poll); end
            % Closing only the supervisor socket requests finish-layer/pause.
            obj.closeSocket();
        end
    end
    methods (Access=private)
        function id=run(obj)
            if ~isfield(obj.Snapshot,'run'), error('WPScan:Disconnected','Connect to the controller first.'); end
            id=obj.Snapshot.run;
        end
        function command(obj,operation,extra)
            if ~obj.Connected || obj.Pending
                error('WPScan:Pending','Connect and wait for the previous command result.');
            end
            request=struct('v',1,'op',operation,'session',obj.Snapshot.session, ...
                'seq',obj.Snapshot.lastCommand+1);
            names=fieldnames(extra);
            for k=1:numel(names), request.(names{k})=extra.(names{k}); end
            obj.Pending=true;
            obj.PendingSequence=request.seq;
            try, obj.send(request);
            catch err, obj.fail(err.message); rethrow(err); end
        end
        function send(obj,request)
            text=jsonencode(request);
            if numel(unicode2native(text,'UTF-8'))>4094
                error('WPScan:Protocol','Controller request exceeds the message limit.');
            end
            writeline(obj.Socket,text);
            if obj.Outstanding==0, obj.Requested=tic; end
            obj.Outstanding=obj.Outstanding+1;
        end
        function poll(obj)
            if obj.Closing || isempty(obj.Socket), return; end
            try
                if obj.Outstanding>0
                    if toc(obj.Requested)>2, error('WPScan:Timeout','Controller reply timed out. Reconnect to inspect its state.'); end
                else
                    obj.send(struct('v',1,'op','snapshot'));
                end
            catch err, obj.fail(err.message); end
        end
        function receive(obj)
            if obj.Closing || isempty(obj.Socket), return; end
            try
                if obj.Socket.NumBytesAvailable>65536
                    error('WPScan:Protocol','Controller reply exceeds the message limit.');
                end
                reply=jsondecode(char(readline(obj.Socket)));
                if ~isfield(reply,'v') || reply.v~=1 || ~isfield(reply,'ok')
                    error('WPScan:Protocol','Invalid controller reply.');
                end
                obj.Outstanding=max(0,obj.Outstanding-1);
                if obj.Outstanding>0, obj.Requested=tic; end
                if ~reply.ok
                    obj.Pending=false;
                    error('WPScan:Rejected','%s',reply.error);
                end
                if ~isfield(reply,'mode') || ~strcmp(reply.mode,obj.ExpectedMode)
                    error('WPScan:Mode','Expected a %s scan controller.',obj.ExpectedMode);
                end
                obj.Snapshot=reply;
                if isfield(reply,'seq') && isequal(reply.seq,obj.PendingSequence)
                    obj.Pending=false; obj.PendingSequence=[];
                end
                obj.Connected=true;
                obj.LastError='';
                notify(obj,'StateChanged');
            catch err, obj.fail(err.message); end
        end
        function fail(obj,message)
            obj.LastError=message;
            obj.closeSocket();
            notify(obj,'StateChanged');
        end
        function closeSocket(obj)
            if ~isempty(obj.Socket), configureCallback(obj.Socket,'off'); end
            obj.Socket=[];
            obj.Connected=false; obj.Pending=false; obj.Outstanding=0; obj.PendingSequence=[];
        end
    end
end
