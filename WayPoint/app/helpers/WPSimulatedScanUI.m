classdef WPSimulatedScanUI < handle
    % Connects WayPoint to the simulated scan and stage processes independently.
    properties (Access=private)
        App
        Config
        PauseButton
        ResumeButton
        Timer
        StageClient=[]
        StagePending=false
        StageBuffer=''
        StageRequested
        LastConnect
        PositionValid=false
        Process=[]
        ScanBuffer=''
        JobFile=''
        ExportedPlan=[]
        State='Idle'
        Closing=false
    end
    methods
        function obj=WPSimulatedScanUI(app,config)
            obj.App=app;
            obj.Config=config;
            grid=app.StartScanButton.Parent;
            grid.ColumnWidth={'1x','1x','1x','1x','1x'};
            obj.PauseButton=uibutton(grid,'Text','Pause','Tag','WPSimPause', ...
                'ButtonPushedFcn',@(~,~)obj.command('PAUSE','Pausing'));
            obj.PauseButton.Layout.Row=1;
            obj.PauseButton.Layout.Column=3;
            obj.ResumeButton=uibutton(grid,'Text','Resume','Tag','WPSimResume', ...
                'ButtonPushedFcn',@(~,~)obj.command('RESUME','Resuming'));
            obj.ResumeButton.Layout.Row=1;
            obj.ResumeButton.Layout.Column=4;
            app.CancelScanButton.Layout.Column=5;
            app.StagePositionLabel.Layout.Column=[1 3];
            app.StagePositionLabel.Text='Simulation XYZ: connecting';
            app.ScanStatusLabel.Text='Simulation: select an object and click Slice';
            setappdata(app.UIFigure,'WPSimulatedStagePosition',nan(1,3));
            app.SliceButton.ButtonPushedFcn=@(~,~)obj.prepare();
            app.StartScanButton.ButtonPushedFcn=@(~,~)obj.startScan();
            app.CancelScanButton.ButtonPushedFcn=@(~,~)obj.command('CANCEL','Cancelling');
            obj.LastConnect=[];
            obj.Timer=timer('ExecutionMode','fixedSpacing','Period',.1, ...
                'BusyMode','drop','TimerFcn',@(~,~)obj.update());
            obj.updateButtons();
            start(obj.Timer);
        end
        function delete(obj)
            if obj.Closing, return; end
            obj.Closing=true;
            if ~isempty(obj.Timer), stop(obj.Timer); delete(obj.Timer); end
            obj.closeStage();
            if ~isempty(obj.Process) && obj.Process.isAlive()
                % EOF signals a disconnected supervisor. The controller owns the run.
                try, obj.Process.getOutputStream().close(); catch, end
            else
                obj.removeJob();
            end
        end
    end
    methods (Access=private)
        function prepare(obj)
            if ~obj.idle(), return; end
            file=[tempname '.wpjob'];
            try
                wpPrepareScanPlan(obj.App,@sliceObject);
                geometry=obj.App.hScanPlan;
                wpWriteSimulationJob(geometry,file);
                obj.removeJob();
                obj.JobFile=file;
                % Retain file generation identity without a second geometry copy.
                obj.ExportedPlan=geometry.Execution;
                obj.setState('Idle','Ready to start');
            catch err
                if isfile(file), delete(file); end
                obj.removeJob();
                obj.setState('Fault',err.message);
            end
            obj.updateButtons();
        end
        function startScan(obj)
            if ~obj.idle() || ~obj.PositionValid, return; end
            try
                plan=wpValidatedScanPlan(obj.App);
                if ~isfile(obj.JobFile) || ~isequaln(plan.Execution,obj.ExportedPlan)
                    error('WPScan:JobFile','Click Slice to save the simulation job.');
                end
                args={obj.Config.Executable,obj.JobFile,'--interactive','--stage-port', ...
                    num2str(obj.Config.StagePort),'--clock-hz',num2str(obj.Config.ClockHz)};
                argumentsList=java.util.ArrayList();
                for k=1:numel(args), argumentsList.add(java.lang.String(args{k})); end
                builder=java.lang.ProcessBuilder(argumentsList);
                builder.redirectErrorStream(true);
                obj.ScanBuffer='';
                obj.Process=builder.start();
                obj.setState('Starting','Starting');
            catch err
                obj.setState('Fault',err.message);
            end
            obj.updateButtons();
        end
        function command(obj,command,state)
            allowed=strcmp(command,'CANCEL') || ...
                (strcmp(command,'PAUSE') && any(strcmp(obj.State,{'Starting','Running','Recovering','Resuming'}))) || ...
                (strcmp(command,'RESUME') && strcmp(obj.State,'Paused'));
            if ~allowed || isempty(obj.Process) || ~obj.Process.isAlive(), return; end
            try
                stream=obj.Process.getOutputStream();
                bytes=int8(sprintf('%s\n',command));
                stream.write(bytes,int32(0),int32(numel(bytes)));
                stream.flush();
                obj.setState(state,state);
            catch err
                obj.App.ScanStatusLabel.Text=['Simulation command failed: ' err.message];
            end
            obj.updateButtons();
        end
        function update(obj)
            if obj.Closing || ~isgraphics(obj.App.UIFigure), return; end
            obj.readStage();
            obj.readScan();
            obj.updateButtons();
        end
        function readStage(obj)
            try
                if isempty(obj.StageClient)
                    if ~isempty(obj.LastConnect) && toc(obj.LastConnect)<1, return; end
                    obj.LastConnect=tic;
                    obj.StageClient=java.net.Socket();
                    obj.StageClient.connect(java.net.InetSocketAddress('127.0.0.1',int32(obj.Config.StagePort)),int32(100));
                end
                bytes=readAvailable(obj.StageClient.getInputStream());
                if ~isempty(bytes)
                    obj.StageBuffer=[obj.StageBuffer char(bytes)];
                    newlineIndex=find(obj.StageBuffer==newline,1);
                    if ~isempty(newlineIndex)
                        row=obj.StageBuffer(1:newlineIndex-1);
                        obj.StageBuffer=obj.StageBuffer(newlineIndex+1:end);
                        values=sscanf(row,'POSITION %f %f %f %d');
                        if numel(values)~=4 || any(~isfinite(values))
                            error('WPScan:StageReply','Invalid stage position reply.');
                        end
                        p=values(1:3).';
                        obj.PositionValid=true;
                        obj.StagePending=false;
                        obj.App.StagePositionLabel.Tooltip='Measured by StageController';
                        setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',p);
                        moving='';
                        if values(4), moving=' (moving)'; end
                        obj.App.StagePositionLabel.Text=sprintf('Simulation XYZ: %.3f, %.3f, %.3f µm%s',p,moving);
                    end
                end
                if numel(obj.StageBuffer)>512 || (obj.StagePending && toc(obj.StageRequested)>.6)
                    error('WPScan:StageReply','Timed out waiting for the simulator position.');
                end
                if ~obj.StagePending
                    stream=obj.StageClient.getOutputStream();
                    bytes=int8(sprintf('POSITION\n'));
                    stream.write(bytes,int32(0),int32(numel(bytes)));
                    stream.flush();
                    obj.StageRequested=tic;
                    obj.StagePending=true;
                end
            catch err
                obj.closeStage();
                obj.StageBuffer='';
                obj.StagePending=false;
                obj.PositionValid=false;
                setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',nan(1,3));
                obj.App.StagePositionLabel.Text='Simulation XYZ: unavailable (see tooltip)';
                obj.App.StagePositionLabel.Tooltip=err.message;
            end
        end
        function readScan(obj)
            if isempty(obj.Process), return; end
            stream=obj.Process.getInputStream();
            bytes=readAvailable(stream);
            obj.ScanBuffer=[obj.ScanBuffer native2unicode(bytes,'UTF-8')];
            while true
                newlineIndex=find(obj.ScanBuffer==newline,1);
                if isempty(newlineIndex), break; end
                message=strtrim(obj.ScanBuffer(1:newlineIndex-1));
                obj.ScanBuffer=obj.ScanBuffer(newlineIndex+1:end);
                if startsWith(message,'STATUS ')
                    status=message(8:end);
                    state=regexp(status,'^\w+','match','once');
                    pending=any(strcmp(obj.State,{'Pausing','Cancelling','Resuming'}));
                    update=~pending || any(strcmp(state,{'Paused','Completed','Cancelled'})) || ...
                        (strcmp(obj.State,'Resuming') && any(strcmp(state,{'Running','Recovering'})));
                    if update, obj.setState(state,status); end
                elseif startsWith(message,'Simulation failed:')
                    obj.setState('Fault',message);
                end
            end
            if ~obj.Process.isAlive() && stream.available()==0
                obj.Process=[];
                if ~obj.idle()
                    obj.setState('Fault','ScanController exited before reporting a final state.');
                end
            end
        end
        function setState(obj,state,message)
            obj.State=state;
            setappdata(obj.App.UIFigure,'WPScanRunning',~obj.idle());
            obj.App.ScanStatusLabel.Text=['Simulation: ' message];
        end
        function yes=idle(obj)
            yes=any(strcmp(obj.State,{'Idle','Completed','Cancelled','Fault'}));
        end
        function updateButtons(obj)
            idle=obj.idle() && isempty(obj.Process);
            obj.App.SliceButton.Enable=onoff(idle);
            obj.App.StartScanButton.Enable=onoff(idle && obj.PositionValid && ...
                isfile(obj.JobFile) && wpScanPlanMatchesSelection(obj.App));
            obj.App.CancelScanButton.Enable=onoff(~isempty(obj.Process) && ~obj.idle() && ~strcmp(obj.State,'Cancelling'));
            obj.PauseButton.Enable=onoff(any(strcmp(obj.State,{'Starting','Running','Recovering','Resuming'})));
            obj.ResumeButton.Enable=onoff(strcmp(obj.State,'Paused') && obj.PositionValid);
        end
        function removeJob(obj)
            if isfile(obj.JobFile), delete(obj.JobFile); end
            obj.JobFile='';
            obj.ExportedPlan=[];
        end
        function closeStage(obj)
            if isempty(obj.StageClient), return; end
            try, obj.StageClient.close(); catch, end
            obj.StageClient=[];
        end
    end
end

function bytes=readAvailable(stream)
    n=min(double(stream.available()),8192);
    bytes=zeros(1,n,'uint8');
    for k=1:n, bytes(k)=stream.read(); end
end

function value=onoff(yes)
    if yes, value='on'; else, value='off'; end
end
