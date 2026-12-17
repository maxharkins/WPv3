classdef Scientifica < dabs.resources.devices.MotorController
    % ScanImage 2023 device adapter for the session-owned WayPoint Z worker.
    properties
        AcquisitionOpenLoop = false
        SupersededAcquisitionIDs = []
        PendingMoveResponseTimeout_s = 11
    end
    properties (SetObservable, SetAccess=protected, AbortSet)
        lastKnownPosition = [NaN NaN NaN]
        isMoving = false
        isHomed = false
    end

    properties (SetObservable, SetAccess=protected)
        numAxes = 3
        autoPositionUpdate = true
    end

    properties (Access=private)
        Process = []
        Reader = []
        Stderr = []
        Timer = []
        Draining = false
        PendingId = 0
        NextId = 0
        Callback = []
        LastResult = ''
        SampleRequest = []
        LastPositionTime = []
        StopRequest = []
        MoveRequest = []
        LastReply = ''
        LastReplyTime = []
        PositionAgeAtReceipt = Inf
        NextRequestId = 0
        SampleId = 0
        StopId = 0
        StopConfirmed = true
        StartTimer = true
        ClockAnchor = []
        ClockAnchorWorkerMs = NaN
        LastCompletionAge_s = NaN
    end

    properties (SetAccess=private)
        SessionID = ''
        LastSubmittedMoveID = 0
        CompletedMoveID = 0
    end

    methods (Static)
        function names = getDescriptiveNames()
            names = {'Motor Controller\WayPoint Scientifica Z'};
        end
    end

    methods
        function obj = Scientifica(name,startTimer)
            obj@dabs.resources.devices.MotorController(name);
            if nargin>=2
                validateattributes(startTimer,{'logical'},{'scalar'});
                obj.StartTimer=startTimer;
            end
            obj.reinit();
        end

        function delete(obj)
            obj.deinit();
        end

        function reinit(obj)
            obj.deinit();
            obj.SessionID = char(java.util.UUID.randomUUID());
            obj.LastSubmittedMoveID = 0;
            obj.CompletedMoveID = 0;
            obj.ClockAnchor=[]; obj.ClockAnchorWorkerMs=NaN; obj.LastCompletionAge_s=NaN;
            obj.LastReply = '';
            obj.LastReplyTime = [];
            try
                config = getenv('WAYPOINT_Z_CONFIG');
                assert(isfile(config) && ~contains(config,'"'),'Set WAYPOINT_Z_CONFIG to the Z worker JSON file.');
                settings = jsondecode(fileread(config));
                if strcmp(settings.mode,'hardware')
                    source = which('scanimage.components.Motors');
                    assert(~isempty(source) && count(fileread(source),'waypointz.Scientifica: propagate motor failure') == 2, ...
                        'Install the WayPoint Z failure guard in this ScanImage copy before enabling hardware.');
                end
                worker = fullfile(fileparts(fileparts(mfilename('fullpath'))),'wpZWorker.ps1');
                info = System.Diagnostics.ProcessStartInfo();
                info.FileName = fullfile(getenv('SystemRoot'),'System32','WindowsPowerShell','v1.0','powershell.exe');
                info.Arguments = sprintf('-NoProfile -NonInteractive -ExecutionPolicy RemoteSigned -File "%s" -Config "%s"',worker,config);
                info.UseShellExecute = false;
                info.CreateNoWindow = true;
                info.RedirectStandardInput = true;
                info.RedirectStandardOutput = true;
                info.RedirectStandardError = true;
                obj.Process = System.Diagnostics.Process.Start(info);
                obj.Reader = obj.Process.StandardOutput.ReadLineAsync();
                obj.Stderr = obj.Process.StandardError.ReadToEndAsync();
                obj.errorMsg = '';
                started = tic;
                while ~obj.isHomed && isempty(obj.errorMsg) && toc(started)<5
                    obj.drain();
                    pause(.01);
                end
                assert(obj.isHomed && isempty(obj.errorMsg),'WayPoint Z startup failed. %s',obj.errorMsg);
                if obj.StartTimer
                    obj.Timer = timer('ExecutionMode','fixedSpacing','Period',.02, ...
                        'TimerFcn',@(~,~)obj.tick());
                    start(obj.Timer);
                end
            catch ME
                obj.deinit();
                obj.fault(ME.message);
            end
        end

        function deinit(obj)
            if ~isempty(obj.Timer)
                stop(obj.Timer);
                delete(obj.Timer);
                obj.Timer = [];
            end
            if ~isempty(obj.Process)
                process = obj.Process;
                obj.Process = [];
                try
                    process.StandardInput.Close(); % EOF also covers MATLAB process exit.
                    if ~process.WaitForExit(2500)
                        warning('WayPointZ:Shutdown','Z worker shutdown or stop is unconfirmed.');
                    else
                        % A shutdown fault can arrive after normal polling stopped.
                        while ~isempty(obj.Reader) && obj.Reader.IsCompleted
                            line = obj.Reader.Result;
                            if isempty(line), break; end
                            message = jsondecode(char(line));
                            if strcmp(message.state,'fault')
                                warning('WayPointZ:Shutdown','%s',message.detail);
                            end
                            obj.Reader = process.StandardOutput.ReadLineAsync();
                        end
                    end
                catch ME
                    warning('WayPointZ:Shutdown','%s',ME.message);
                end
                process.Dispose();
            end
            obj.Reader = [];
            obj.Stderr = [];
            obj.PendingId = 0;
            obj.SupersededAcquisitionIDs=[];
            obj.AcquisitionOpenLoop=false;
            obj.Callback = [];
            obj.SampleRequest = [];
            obj.StopRequest = [];
            obj.MoveRequest = [];
            obj.LastPositionTime = [];
            obj.PositionAgeAtReceipt = Inf;
            obj.isHomed = false;
            obj.isMoving = false;
            obj.lastKnownPosition = [NaN NaN NaN];
            obj.errorMsg = 'WayPoint Z is offline';
        end

        function position = queryPosition(obj)
            obj.service();
            position = obj.lastKnownPosition;
        end

        function requirePosition(obj,maxAge,service)
            if nargin<2, maxAge=.1; end
            if nargin<3, service=@()[]; end
            obj.service();
            started = tic;
            while isempty(obj.errorMsg) && obj.isHomed && ~obj.isMoving
                service();
                if obj.positionAge()<=maxAge
                    return;
                end
                if toc(started)>=1, break; end
                if isempty(obj.SampleRequest), obj.requestSample(); end
                % Let the worker respond without dispatching MATLAB callbacks.
                pause(.005);
                obj.service();
            end
            error('WayPointZ:UnknownPosition','Z fresh-position check failed at Scientifica.requirePosition: position age %.3f s, allowed %.3f s; wait elapsed %.3f s, timeout 1.000 s; moving=%d, initialized=%d. %s',obj.positionAge(),maxAge,toc(started),obj.isMoving,obj.isHomed,obj.errorMsg);
        end

        function tf = queryMoving(obj)
            obj.service();
            tf = obj.isMoving;
        end

        function move(obj,position,timeout)
            if nargin<3, timeout = []; end
            obj.moveAsync(position);
            obj.moveWaitForFinish(timeout);
        end

        function moveAsync(obj,position,callback)
            if nargin<3, callback = []; end
            if ~obj.AcquisitionOpenLoop, obj.requirePosition(); end
            assert(numel(position)==3 && isreal(position) && all(isnan(position(1:2))) && isfinite(position(3)), ...
                'WayPointZ:InvalidTarget','WayPoint Z accepts only controller axis 3 targets.');
            steps = round(position(3)*100);
            validateattributes(steps,{'numeric'},{'>=',double(intmin('int32')),'<=',double(intmax('int32'))});
            if obj.AcquisitionOpenLoop && obj.PendingId~=0
                obj.SupersededAcquisitionIDs(end+1)=obj.PendingId;
            end
            obj.NextId = obj.NextId+1;
            obj.PendingId = obj.NextId;
            obj.LastSubmittedMoveID = obj.PendingId;
            obj.LastResult = '';
            obj.Callback = callback;
            obj.MoveRequest = tic;
            obj.PendingMoveResponseTimeout_s=11*(1+numel(obj.SupersededAcquisitionIDs));
            obj.isMoving = true;
            obj.StopConfirmed = false;
            obj.send(struct('op','move','id',obj.PendingId,'z',steps,'queue',obj.AcquisitionOpenLoop));
        end

        function moveWaitForFinish(obj,timeout,service)
            if nargin<2 || isempty(timeout), timeout = obj.defaultTimeout_s; end
            if nargin<3, service=@()[]; end
            started = tic;
            while obj.PendingId~=0 && isempty(obj.errorMsg)
                service(); obj.service();
                if obj.PendingId~=0 && toc(started)>=timeout
                    elapsed=toc(started); pending=obj.PendingId;
                    obj.stop();
                    obj.fault(sprintf('Z arrival wait failed at Scientifica.moveWaitForFinish: elapsed %.3f s >= timeout %.3f s; pending move %d.',elapsed,timeout,pending));
                    break;
                end
                if obj.PendingId~=0, pause(.005); end
            end
            assert(isempty(obj.errorMsg) && strcmp(obj.LastResult,'complete'), ...
                'WayPointZ:MoveFailed','Z result check failed at Scientifica.moveWaitForFinish: result=%s (required complete), fault=%s; wait elapsed %.3f s, configured timeout %.3f s. A result/state failure does not necessarily mean this timeout expired.',obj.LastResult,obj.errorMsg,toc(started),timeout);
        end

        function stop(obj)
            if isempty(obj.Process) || obj.Process.HasExited || ~isempty(obj.StopRequest), return; end
            obj.StopRequest = tic;
            obj.NextRequestId=obj.NextRequestId+1; obj.StopId=obj.NextRequestId;
            obj.StopConfirmed=false;
            obj.isMoving = true;
            obj.send(struct('op','stop','id',obj.StopId));
        end

        function stopAndWait(obj,timeout,service)
            if nargin<2, timeout=2; end
            if nargin<3, service=@()[]; end
            obj.drain();
            if obj.StopConfirmed, return; end
            obj.stop(); started=tic;
            while ~obj.StopConfirmed
                service(); obj.drain();
                if obj.StopConfirmed, break; end
                if isempty(obj.Process) || obj.Process.HasExited
                    obj.drain();
                    if obj.StopConfirmed, break; end
                    error('WayPointZ:StopUnconfirmed', ...
                        'Z worker exited without a confirmed stop. Original fault: %s',obj.errorMsg);
                end
                if toc(started)>timeout
                    error('WayPointZ:StopUnconfirmed','Z stop wait failed at Scientifica.stopAndWait: elapsed %.3f s > timeout %.3f s.',toc(started),timeout);
                end
                pause(.005);
            end
        end

        function service(obj)
            % Watchdogs must also run when MATLAB's timer is delayed.
            obj.tick();
        end

        function age=positionAge(obj)
            age=Inf;
            if ~isempty(obj.LastPositionTime)
                age=obj.PositionAgeAtReceipt+toc(obj.LastPositionTime);
            end
        end

        function state=getMoveState(obj)
            obj.service();
            timerRunning=~isempty(obj.Timer) && isvalid(obj.Timer) && strcmp(obj.Timer.Running,'on');
            workerAlive=false;
            try
                workerAlive=~isempty(obj.Process) && ~obj.Process.HasExited;
            catch
                % A disposed child process is not live telemetry.
            end
            state=struct('SessionID',obj.SessionID,'SubmittedID',obj.LastSubmittedMoveID, ...
                'PendingID',obj.PendingId,'CompletedID',obj.CompletedMoveID, ...
                'Moving',obj.isMoving,'Fault',obj.errorMsg,'PositionAge_s',obj.positionAge(), ...
                'StopConfirmed',obj.StopConfirmed, ...
                'PendingSampleAge_s',obj.requestAge(obj.SampleRequest), ...
                'LastReplyAge_s',obj.requestAge(obj.LastReplyTime), ...
                'TimerRunning',timerRunning,'WorkerAlive',workerAlive, ...
                'LastCompletionAge_s',obj.LastCompletionAge_s);
        end

        function startHoming(~)
            error('WayPointZ:Homing','The Scientifica Z worker does not provide homing.');
        end
    end

    methods (Access=private)
        function send(obj,request)
            try
                obj.Process.StandardInput.WriteLine(jsonencode(request));
                obj.Process.StandardInput.Flush();
            catch ME
                obj.fault(ME.message);
                rethrow(ME);
            end
        end

        function tick(obj)
            try
                obj.drain();
                if ~isempty(obj.errorMsg), return; end % terminal faults are not pending timeouts
                ages = [obj.requestAge(obj.SampleRequest), obj.requestAge(obj.StopRequest), ...
                    obj.requestAge(obj.MoveRequest)];
                limits=[1 1.5 obj.PendingMoveResponseTimeout_s];
                expired = ages > limits;
                if any(expired)
                    requests = {'sample','stop','move'};
                    failures=arrayfun(@(i)sprintf('%s elapsed %.3f s > timeout %.3f s',requests{i},ages(i),limits(i)),find(expired),'UniformOutput',false);
                    detail = sprintf(['Z response check failed at Scientifica.tick: %s. Pending ages in seconds ' ...
                        '[sample, stop, move]: [%.3f, %.3f, %.3f]. Pending move ID: %d. ' ...
                        'Last reply (%.3f s ago): %s. Prior worker error: %s.'], ...
                        strjoin(failures,'; '),ages(1),ages(2),ages(3),obj.PendingId, ...
                        obj.requestAge(obj.LastReplyTime),obj.LastReply,obj.errorMsg);
                    obj.fault(detail);
                    obj.deinit();
                    obj.fault([detail ' Reinitialize Z after checking the controller.']);
                    warning('WayPointZ:ResponseTimeout','%s',detail);
                elseif isempty(obj.errorMsg) && obj.PendingId==0 && isempty(obj.StopRequest) && isempty(obj.SampleRequest)
                    obj.requestSample();
                end
            catch ME
                obj.fault(ME.message);
            end
        end

        function age = requestAge(~,started)
            age = NaN;
            if ~isempty(started),age = toc(started);end
        end

        function requestSample(obj)
            obj.SampleRequest = tic;
            obj.NextRequestId=obj.NextRequestId+1; obj.SampleId=obj.NextRequestId;
            obj.send(struct('op','sample','id',obj.SampleId));
        end

        function drain(obj)
            if obj.Draining || isempty(obj.Reader), return; end
            obj.Draining = true;
            reset = onCleanup(@()obj.endDrain());
            while obj.Reader.IsCompleted
                line = obj.Reader.Result;
                if isempty(line)
                    detail = '';
                    if obj.Stderr.IsCompleted, detail = char(obj.Stderr.Result); end
                    obj.Reader = [];
                    if isempty(obj.errorMsg), obj.fault(['Z worker exited. ' detail]); end
                    return;
                end
                obj.Reader = obj.Process.StandardOutput.ReadLineAsync();
                obj.LastReply = char(line);
                obj.LastReplyTime = tic;
                obj.accept(jsondecode(obj.LastReply));
                if isempty(obj.Reader), return; end
            end
        end

        function endDrain(obj)
            obj.Draining = false;
        end

        function accept(obj,message)
            assert(isfield(message,'protocol') && message.protocol==3, ...
                'WayPointZ:Protocol','Restart ScanImage with the matching version-3 Z worker and adapter.');
            if strcmp(message.state,'fault')
                confirmed=isfield(message,'motionOutcome') && ...
                    any(strcmp(message.motionOutcome,{'not_dispatched','stopped'}));
                obj.fault(message.detail,confirmed);
                return;
            end
            % Even a faulted adapter must consume a matching stop ack.
            if strcmp(message.state,'stopAck')
                if ~isfield(message,'sampleId') || message.sampleId~=obj.StopId, return; end
                obj.StopRequest=[]; obj.StopConfirmed=true; obj.isMoving=false;
                obj.PendingId=0; obj.MoveRequest=[]; obj.Callback=[]; obj.LastResult='stopped';
                obj.SupersededAcquisitionIDs=[];
                return;
            end
            if ~isempty(obj.errorMsg), return; end
            sampledAt = [];
            if isfield(message,'id') && ismember(message.id,obj.SupersededAcquisitionIDs)
                if strcmp(message.state,'rejected')
                    obj.fault(['Queued Z acquisition command rejected: ' message.detail]);
                end
                if any(strcmp(message.state,{'complete','stopped','rejected'}))
                    obj.SupersededAcquisitionIDs(obj.SupersededAcquisitionIDs==message.id)=[];
                end
                if any(strcmp(message.state,{'dispatched','complete','stopped','rejected'})), return; end
            end
            if any(strcmp(message.state,{'ready','busy','sampleSkipped'}))
                if ~isfield(message,'sampleId') || message.sampleId~=obj.SampleId
                    % Only the unsolicited startup ready can lack a request.
                    if obj.isHomed, return; end
                end
                sampledAt = obj.SampleRequest;
                obj.SampleRequest = [];
            elseif any(strcmp(message.state,{'complete','dispatched'}))
                assert(message.id==obj.PendingId,'WayPointZ:MoveMismatch','Unexpected Z move result ID.');
                sampledAt=obj.MoveRequest;
            end
            if ~isempty(message.position)
                obj.PositionAgeAtReceipt=Inf;
                if ~isempty(sampledAt) && isfield(message,'requestMs') && isfield(message,'positionMs') && ...
                        message.requestMs>=0 && message.positionMs>=message.requestMs
                    % Request send precedes worker receive. Subtracting only
                    % worker processing time gives a conservative age bound,
                    % including pipe backlog, without synchronizing clocks.
                    % Worker timestamps have 1 ms resolution; include their
                    % quantization uncertainty in the conservative age bound.
                    obj.PositionAgeAtReceipt=max(0,toc(sampledAt)-(message.positionMs-message.requestMs)/1000)+.001;
                    obj.ClockAnchor=sampledAt; obj.ClockAnchorWorkerMs=message.requestMs;
                elseif strcmp(message.state,'telemetry') && ~isempty(obj.ClockAnchor) && ...
                        isfield(message,'positionMs') && message.positionMs>=obj.ClockAnchorWorkerMs
                    elapsed=toc(obj.ClockAnchor);
                    if elapsed<=3
                        % A correlated send/receive pair bounds the worker
                        % clock offset. Preserve pipe delay; include timestamp
                        % quantization and a conservative 1 ms/s drift margin.
                        obj.PositionAgeAtReceipt=max(0,elapsed- ...
                            (message.positionMs-obj.ClockAnchorWorkerMs)/1000)+.001+.001*elapsed;
                    end
                end
                obj.LastPositionTime = tic;
                obj.lastKnownPosition = reshape(double(message.position),1,3)/100;
                obj.isHomed = true;
            end
            switch message.state
                case {'dispatched','sampleSkipped'}
                case 'ready'
                    obj.isMoving = obj.PendingId~=0 || ~isempty(obj.StopRequest);
                    obj.StopConfirmed=~obj.isMoving;
                case 'busy'
                    obj.isMoving = true;
                case 'telemetry'
                    obj.isMoving=logical(message.moving) || obj.PendingId~=0 || ~isempty(obj.StopRequest);
                    if ~obj.isMoving, obj.StopConfirmed=true; end
                case {'complete','stopped','rejected'}
                    assert(message.id==obj.PendingId,'WayPointZ:MoveMismatch','Unexpected Z move result ID.');
                    obj.PendingId = 0;
                    obj.MoveRequest = [];
                    obj.LastResult = strtrim([message.state ' ' message.detail]);
                    callback = obj.Callback;
                    obj.Callback = [];
                    obj.isMoving = ~isempty(obj.StopRequest);
                    if strcmp(message.state,'complete') && isempty(obj.StopRequest)
                        obj.LastCompletionAge_s=obj.PositionAgeAtReceipt;
                        obj.CompletedMoveID=message.id;
                        obj.StopConfirmed=true;
                        if ~isempty(callback), callback(); end
                    elseif strcmp(message.state,'complete')
                        obj.LastResult = 'stopped';
                    elseif strcmp(message.state,'rejected')
                        obj.fault(obj.LastResult);
                    end
                otherwise
                    error('WayPointZ:Protocol','Unknown worker state %s.',message.state);
            end
        end

        function fault(obj,detail,stopConfirmed)
            if nargin<3, stopConfirmed=false; end
            % Retain the first fault rather than replacing it with an EOF,
            % broken-pipe error or a watchdog for the already-failed move.
            if ~isempty(obj.errorMsg) && ~strcmp(obj.errorMsg,'WayPoint Z is offline'), return; end
            obj.errorMsg = char(detail);
            obj.PendingId=0; obj.MoveRequest=[]; obj.SampleRequest=[];
            obj.StopConfirmed=stopConfirmed;
            obj.isHomed = false;
            obj.isMoving = ~stopConfirmed;
            obj.lastKnownPosition = [NaN NaN NaN];
            obj.LastPositionTime = [];
            obj.Callback = [];
        end
    end
end
