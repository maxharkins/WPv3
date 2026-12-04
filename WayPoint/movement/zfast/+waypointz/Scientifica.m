classdef Scientifica < dabs.resources.devices.MotorController
    % ScanImage 2023 device adapter for the session-owned WayPoint Z worker.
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
    end

    methods (Static)
        function names = getDescriptiveNames()
            names = {'Motor Controller\WayPoint Scientifica Z'};
        end
    end

    methods
        function obj = Scientifica(name)
            obj@dabs.resources.devices.MotorController(name);
            obj.reinit();
        end

        function delete(obj)
            obj.deinit();
        end

        function reinit(obj)
            obj.deinit();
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
                obj.Timer = timer('ExecutionMode','fixedSpacing','Period',.02, ...
                    'TimerFcn',@(~,~)obj.tick());
                start(obj.Timer);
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
            obj.Callback = [];
            obj.SampleRequest = [];
            obj.StopRequest = [];
            obj.MoveRequest = [];
            obj.LastPositionTime = [];
            obj.isHomed = false;
            obj.isMoving = false;
            obj.lastKnownPosition = [NaN NaN NaN];
            obj.errorMsg = 'WayPoint Z is offline';
        end

        function position = queryPosition(obj)
            obj.drain();
            position = obj.lastKnownPosition;
        end

        function requirePosition(obj)
            obj.drain();
            started = tic;
            while isempty(obj.errorMsg) && obj.isHomed && ~obj.isMoving
                if ~isempty(obj.LastPositionTime) && toc(obj.LastPositionTime)<.35
                    return;
                end
                if toc(started)>=.35, break; end
                if isempty(obj.SampleRequest), obj.requestSample(); end
                % Let the worker respond without dispatching MATLAB callbacks.
                System.Threading.Thread.Sleep(int32(5));
                obj.drain();
            end
            error('WayPointZ:UnknownPosition','WayPoint Z position is unavailable or stale. %s',obj.errorMsg);
        end

        function tf = queryMoving(obj)
            obj.drain();
            tf = obj.isMoving;
        end

        function move(obj,position,timeout)
            if nargin<3, timeout = []; end
            obj.moveAsync(position);
            obj.moveWaitForFinish(timeout);
        end

        function moveAsync(obj,position,callback)
            if nargin<3, callback = []; end
            obj.requirePosition();
            assert(numel(position)==3 && isreal(position) && all(isnan(position(1:2))) && isfinite(position(3)), ...
                'WayPointZ:InvalidTarget','WayPoint Z accepts only controller axis 3 targets.');
            steps = round(position(3)*100);
            validateattributes(steps,{'numeric'},{'>=',double(intmin('int32')),'<=',double(intmax('int32'))});
            obj.NextId = obj.NextId+1;
            obj.PendingId = obj.NextId;
            obj.LastResult = '';
            obj.Callback = callback;
            obj.MoveRequest = tic;
            obj.isMoving = true;
            obj.send(struct('op','move','id',obj.PendingId,'z',steps));
        end

        function moveWaitForFinish(obj,timeout)
            if nargin<2 || isempty(timeout), timeout = obj.defaultTimeout_s; end
            started = tic;
            while obj.PendingId~=0 && isempty(obj.errorMsg)
                obj.drain();
                if obj.PendingId~=0 && toc(started)>=timeout
                    obj.stop();
                    obj.fault('Timed out waiting for verified Z arrival');
                    break;
                end
                if obj.PendingId~=0, pause(.005); end
            end
            assert(isempty(obj.errorMsg) && strcmp(obj.LastResult,'complete'), ...
                'WayPointZ:MoveFailed','Z arrival was not verified. %s %s',obj.LastResult,obj.errorMsg);
        end

        function stop(obj)
            if isempty(obj.Process) || obj.Process.HasExited || ~isempty(obj.StopRequest), return; end
            obj.StopRequest = tic;
            obj.isMoving = true;
            obj.send(struct('op','stop'));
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
                ages = [obj.requestAge(obj.SampleRequest), obj.requestAge(obj.StopRequest), ...
                    obj.requestAge(obj.MoveRequest)];
                expired = ages > [.35 1.5 11];
                if any(expired)
                    requests = {'sample','stop','move'};
                    detail = sprintf(['Z worker response timed out (%s). Pending ages in seconds ' ...
                        '[sample, stop, move]: [%.3f, %.3f, %.3f]. Pending move ID: %d. ' ...
                        'Last reply (%.3f s ago): %s. Prior worker error: %s.'], ...
                        strjoin(requests(expired),', '),ages(1),ages(2),ages(3),obj.PendingId, ...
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
            obj.send(struct('op','sample'));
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
            if strcmp(message.state,'fault')
                obj.fault(message.detail);
                return;
            end
            if ~isempty(obj.errorMsg), return; end
            sampledAt = [];
            if any(strcmp(message.state,{'ready','busy','sampleSkipped'}))
                sampledAt = obj.SampleRequest;
                obj.SampleRequest = [];
            end
            if ~isempty(message.position)
                if isempty(sampledAt), sampledAt = tic; end
                obj.LastPositionTime = sampledAt;
                obj.lastKnownPosition = reshape(double(message.position),1,3)/100;
                obj.isHomed = true;
            end
            switch message.state
                case {'dispatched','sampleSkipped'}
                case 'ready'
                    obj.isMoving = obj.PendingId~=0 || ~isempty(obj.StopRequest);
                case 'stopAck'
                    obj.StopRequest = [];
                    obj.isMoving = obj.PendingId~=0;
                case 'busy'
                    obj.isMoving = true;
                case {'complete','stopped','rejected'}
                    assert(message.id==obj.PendingId,'WayPointZ:MoveMismatch','Unexpected Z move result ID.');
                    obj.PendingId = 0;
                    obj.MoveRequest = [];
                    obj.LastResult = strtrim([message.state ' ' message.detail]);
                    callback = obj.Callback;
                    obj.Callback = [];
                    obj.isMoving = ~isempty(obj.StopRequest);
                    if strcmp(message.state,'complete') && isempty(obj.StopRequest)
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

        function fault(obj,detail)
            obj.errorMsg = char(detail);
            obj.isHomed = false;
            obj.isMoving = false;
            obj.lastKnownPosition = [NaN NaN NaN];
            obj.LastPositionTime = [];
            obj.Callback = [];
        end
    end
end
