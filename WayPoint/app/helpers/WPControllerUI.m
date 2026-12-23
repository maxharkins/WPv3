classdef WPControllerUI < handle
    % Simulation commissioning UI; processes outlive the app and its sockets.
    properties (Access=private)
        App
        Client
        Listener
        Timer
        Stage=[]
        StagePending=false
        StageTime=[]
        StagePort
        Job=''
        Execution=[]
        PauseButton
        ResumeButton
        ReconnectButton
        Closing=false
    end
    methods
        function obj=WPControllerUI(app,config)
            obj.App=app; obj.StagePort=config.StagePort;
            grid=app.StartScanButton.Parent;
            grid.ColumnWidth={'1x','1x','1x','1x','1x','1x'};
            obj.PauseButton=uibutton(grid,'Text','Pause','ButtonPushedFcn',@(~,~)obj.act(@()obj.Client.pause()));
            obj.PauseButton.Layout.Column=3;
            obj.ResumeButton=uibutton(grid,'Text','Resume','ButtonPushedFcn',@(~,~)obj.act(@()obj.Client.resume()));
            obj.ResumeButton.Layout.Column=4;
            obj.ReconnectButton=uibutton(grid,'Text','Reconnect','ButtonPushedFcn',@(~,~)obj.Client.connect());
            obj.ReconnectButton.Layout.Column=5;
            app.CancelScanButton.Layout.Column=6;
            app.SliceButton.ButtonPushedFcn=@(~,~)obj.prepare();
            app.StartScanButton.ButtonPushedFcn=@(~,~)obj.act(@()obj.startScan());
            app.CancelScanButton.ButtonPushedFcn=@(~,~)obj.act(@()obj.Client.cancel());
            setappdata(app.UIFigure,'WPSimulatedStagePosition',nan(1,3));
            obj.Client=WPScanControllerClient(config.ScanPort);
            obj.Listener=addlistener(obj.Client,'StateChanged',@(~,~)obj.update());
            obj.Timer=timer('ExecutionMode','fixedSpacing','Period',.2,'BusyMode','drop', ...
                'TimerFcn',@(~,~)obj.pollStage());
            start(obj.Timer); obj.update();
        end
        function delete(obj)
            if obj.Closing, return; end
            obj.Closing=true;
            if ~isempty(obj.Timer) && isvalid(obj.Timer), stop(obj.Timer); delete(obj.Timer); end
            if ~isempty(obj.Stage), configureCallback(obj.Stage,'off'); obj.Stage=[]; end
            delete(obj.Listener); delete(obj.Client);
            % Saved jobs remain available for the persistent run/reconnect.
        end
    end
    methods (Access=private)
        function startScan(obj)
            plan=wpValidatedScanPlan(obj.App);
            if ~isfile(obj.Job) || ~isequaln(plan.Execution,obj.Execution)
                error('WPScan:Job','Slice the selected object to save its finished job.');
            end
            obj.Client.startJob(obj.Job);
        end
        function prepare(obj)
            obj.act(@saveJob);
            function saveJob()
                wpPrepareScanPlan(obj.App,@sliceObject);
                folder=fullfile(obj.App.Config.WorkspaceDir,'output','controller-jobs');
                if ~isfolder(folder), mkdir(folder); end
                file=[tempname(folder) '.wpjob'];
                wpWriteSimulationJob(obj.App.hScanPlan,file);
                obj.Job=file;
                obj.Execution=obj.App.hScanPlan.Execution;
                obj.update();
            end
        end
        function act(obj,operation)
            try, operation();
            catch err, obj.App.ScanStatusLabel.Text=['Controller: ' err.message]; end
        end
        function update(obj)
            if obj.Closing || ~isgraphics(obj.App.UIFigure), return; end
            client=obj.Client; state='Disconnected'; snapshot=client.Snapshot;
            if client.Connected, state=snapshot.state; end
            idle=any(strcmp(state,{'Idle','Completed','Cancelled','Faulted'}));
            setappdata(obj.App.UIFigure,'WPScanRunning',~idle && ~strcmp(state,'Disconnected'));
            obj.App.ScanStatusLabel.Text=['Simulation controller: ' state];
            if client.Connected
                obj.App.ScanStatusLabel.Tooltip=sprintf('Job: %s\nCompleted: %d/%d\n%s', ...
                    snapshot.job,snapshot.completed,snapshot.layers,snapshot.error);
            else
                obj.App.ScanStatusLabel.Tooltip=client.LastError;
            end
            ready=client.Connected && ~client.Pending;
            obj.App.SliceButton.Enable=onoff(ready && idle);
            matches=isfile(obj.Job) && wpScanPlanMatchesSelection(obj.App) && ...
                isequaln(obj.App.hScanPlan.Execution,obj.Execution);
            obj.App.StartScanButton.Enable=onoff(ready && idle && matches);
            obj.PauseButton.Enable=onoff(ready && any(strcmp(state,{'Loading','Positioning','Running','Recovering','Resuming'})));
            obj.ResumeButton.Enable=onoff(ready && strcmp(state,'Paused'));
            obj.App.CancelScanButton.Enable=onoff(ready && ~idle && ~strcmp(state,'Disconnected'));
            obj.ReconnectButton.Enable=onoff(~client.Connected);
        end
        function pollStage(obj)
            if obj.Closing, return; end
            try
                if isempty(obj.Stage)
                    obj.Stage=tcpclient('127.0.0.1',obj.StagePort,'Timeout',.5,'ConnectTimeout',.1);
                    configureTerminator(obj.Stage,'LF');
                    configureCallback(obj.Stage,'terminator',@(~,~)obj.readStage());
                end
                if obj.StagePending
                    if toc(obj.StageTime)>1, error('WPScan:Stage','Stage position timed out.'); end
                else
                    writeline(obj.Stage,'POSITION'); obj.StagePending=true; obj.StageTime=tic;
                end
            catch err
                if ~isempty(obj.Stage), configureCallback(obj.Stage,'off'); end
                obj.Stage=[]; obj.StagePending=false;
                setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',nan(1,3));
                obj.App.StagePositionLabel.Text='Simulation XYZ: unavailable';
                obj.App.StagePositionLabel.Tooltip=err.message;
            end
        end
        function readStage(obj)
            if obj.Closing || isempty(obj.Stage), return; end
            try
                if obj.Stage.NumBytesAvailable>512, error('WPScan:Stage','Oversized stage reply.'); end
                p=sscanf(char(readline(obj.Stage)),'POSITION %f %f %f %d');
                if numel(p)~=4 || any(~isfinite(p)), error('WPScan:Stage','Invalid stage reply.'); end
                obj.StagePending=false;
                setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',p(1:3).');
                obj.App.StagePositionLabel.Text=sprintf('Simulation XYZ: %.3f, %.3f, %.3f µm',p(1:3));
            catch err
                configureCallback(obj.Stage,'off'); obj.Stage=[]; obj.StagePending=false;
                setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',nan(1,3));
                obj.App.StagePositionLabel.Tooltip=err.message;
            end
        end
    end
end
function value=onoff(condition)
    if condition, value='on'; else, value='off'; end
end
