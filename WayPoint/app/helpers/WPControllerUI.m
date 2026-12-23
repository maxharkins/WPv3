classdef WPControllerUI < handle
    % Persistent controller UI; processes outlive the app and its sockets.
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
        Hardware=[]
        StageReference=''
        StageValid=false
        StageReceived=[]
        StageSession=''
        StageManual=false
        StageOperation='position'
        StagePanel=[]
        StageControls=struct()
    end
    methods
        function obj=WPControllerUI(app,config)
            obj.App=app; obj.StagePort=config.StagePort;
            if isfield(config,'Hardware'), obj.Hardware=config.Hardware; end
            grid=app.StartScanButton.Parent;
            grid.ColumnWidth={'1x','1x','1x','1x','1x','1x'};
            obj.PauseButton=uibutton(grid,'Text','Pause','ButtonPushedFcn',@(~,~)obj.act(@()obj.Client.pause()));
            obj.PauseButton.Layout.Column=3;
            obj.ResumeButton=uibutton(grid,'Text','Resume','ButtonPushedFcn',@(~,~)obj.act(@()obj.resumeScan()));
            obj.ResumeButton.Layout.Column=4;
            obj.ReconnectButton=uibutton(grid,'Text','Reconnect','ButtonPushedFcn',@(~,~)obj.Client.connect());
            obj.ReconnectButton.Layout.Column=5;
            app.CancelScanButton.Layout.Column=6;
            app.SliceButton.ButtonPushedFcn=@(~,~)obj.prepare();
            app.StartScanButton.ButtonPushedFcn=@(~,~)obj.act(@()obj.startScan());
            app.CancelScanButton.ButtonPushedFcn=@(~,~)obj.act(@()obj.Client.cancel());
            setappdata(app.UIFigure,'WPSimulatedStagePosition',nan(1,3));
            mode='simulation';
            if ~isempty(obj.Hardware), mode='hardware'; end
            obj.Client=WPScanControllerClient(config.ScanPort,mode);
            obj.Listener=addlistener(obj.Client,'StateChanged',@(~,~)obj.update());
            obj.Timer=timer('ExecutionMode','fixedSpacing','Period',.2,'BusyMode','drop', ...
                'TimerFcn',@(~,~)obj.pollStage());
            if ~isempty(obj.Hardware)
                menu=uicontextmenu(app.UIFigure);
                uimenu(menu,'Text','Stage controls...', 'MenuSelectedFcn',@(~,~)obj.openStage());
                app.StagePositionLabel.ContextMenu=menu;
                uipushtool(app.MainToolbar,'Tooltip','Stage connection and movement', ...
                    'ClickedCallback',@(~,~)obj.openStage(),'Tag','WPStageTool');
            end
            start(obj.Timer); obj.update();
        end
        function delete(obj)
            if obj.Closing, return; end
            obj.Closing=true;
            if ~isempty(obj.Timer) && isvalid(obj.Timer), stop(obj.Timer); delete(obj.Timer); end
            if ~isempty(obj.Stage), configureCallback(obj.Stage,'off'); obj.Stage=[]; end
            if isgraphics(obj.StagePanel), delete(obj.StagePanel); end
            delete(obj.Listener); delete(obj.Client);
            % Saved jobs remain available for the persistent run/reconnect.
        end
    end
    methods (Access=private)
        function startScan(obj)
            obj.requireHardware();
            plan=wpValidatedScanPlan(obj.App);
            if ~isfile(obj.Job) || ~isequaln(plan.Execution,obj.Execution)
                error('WPScan:Job','Slice the selected object to save its finished job.');
            end
            obj.Client.startJob(obj.Job);
        end
        function resumeScan(obj)
            obj.requireHardware(); obj.Client.resume();
        end
        function prepare(obj)
            obj.act(@saveJob);
            function saveJob()
                wpPrepareScanPlan(obj.App,@sliceObject);
                folder=fullfile(obj.App.Config.WorkspaceDir,'output','controller-jobs');
                if ~isfolder(folder), mkdir(folder); end
                file=[tempname(folder) '.wpjob'];
                obj.requireHardware();
                wpWriteSimulationJob(obj.App.hScanPlan,file,obj.Hardware);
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
            prefix='Simulation'; modeOK=true;
            if ~isempty(obj.Hardware)
                prefix='Hardware';
                modeOK=isfield(snapshot,'mode') && strcmp(snapshot.mode,'hardware');
            end
            obj.App.ScanStatusLabel.Text=[prefix ' controller: ' state];
            if client.Connected
                obj.App.ScanStatusLabel.Tooltip=sprintf('Job: %s\nCompleted: %d/%d\n%s', ...
                    snapshot.job,snapshot.completed,snapshot.layers,snapshot.error);
            else
                obj.App.ScanStatusLabel.Tooltip=client.LastError;
            end
            ready=client.Connected && ~client.Pending && modeOK;
            obj.App.SliceButton.Enable=onoff(ready && idle);
            matches=isfile(obj.Job) && wpScanPlanMatchesSelection(obj.App) && ...
                isequaln(obj.App.hScanPlan.Execution,obj.Execution);
            stageOK=isempty(obj.Hardware) || (obj.StageValid && ~isempty(obj.StageReceived) && ...
                toc(obj.StageReceived)<1 && strcmp(obj.StageReference,obj.Hardware.stageReference));
            obj.App.StartScanButton.Enable=onoff(ready && idle && matches && stageOK);
            obj.PauseButton.Enable=onoff(ready && any(strcmp(state,{'Loading','Positioning','Running','Recovering','Resuming'})));
            obj.ResumeButton.Enable=onoff(ready && strcmp(state,'Paused') && stageOK);
            obj.App.CancelScanButton.Enable=onoff(ready && ~idle && ~strcmp(state,'Disconnected'));
            obj.ReconnectButton.Enable=onoff(~client.Connected);
            if isgraphics(obj.StagePanel)
                obj.StageControls.Status.Text=obj.App.StagePositionLabel.Text;
                manual=ready && (idle || strcmp(state,'Paused')) && stageOK && ...
                    obj.StageManual && ~obj.StagePending;
                obj.StageControls.Go.Enable=onoff(manual);
            end
        end
        function pollStage(obj)
            if obj.Closing, return; end
            try
                if isempty(obj.Stage)
                    obj.Stage=tcpclient('127.0.0.1',obj.StagePort,'Timeout',.5,'ConnectTimeout',1);
                    configureTerminator(obj.Stage,'LF');
                    configureCallback(obj.Stage,'terminator',@(~,~)obj.readStage());
                end
                if obj.StagePending
                    if toc(obj.StageTime)>1, error('WPScan:Stage','Stage position timed out.'); end
                else
                    if isempty(obj.Hardware), request='POSITION';
                    else, request=jsonencode(struct('v',1,'op','position')); end
                    obj.StageOperation='position';
                    obj.StagePending=true; obj.StageTime=tic; obj.update();
                    writeline(obj.Stage,request);
                end
            catch err
                if ~isempty(obj.Stage), configureCallback(obj.Stage,'off'); end
                obj.Stage=[]; obj.StagePending=false;
                obj.StageValid=false; obj.update();
                setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',nan(1,3));
                obj.App.StagePositionLabel.Text='Stage XYZ: unavailable';
                obj.App.StagePositionLabel.Tooltip=err.message;
            end
        end
        function readStage(obj)
            if obj.Closing || isempty(obj.Stage), return; end
            try
                if obj.Stage.NumBytesAvailable>4096, error('WPScan:Stage','Oversized stage reply.'); end
                line=char(readline(obj.Stage)); prefix='Simulation';
                if isempty(obj.Hardware)
                    p=sscanf(line,'POSITION %f %f %f %d');
                else
                    s=jsondecode(line);
                    if strcmp(obj.StageOperation,'jog')
                        obj.StagePending=false; obj.StageManual=false;
                        assert(s.v==1 && s.ok,'WPScan:Stage','Stage rejected movement.');
                        obj.update(); return
                    end
                    assert(s.v==1 && s.ok && strcmp(s.mode,'hardware') && s.valid && s.ready, ...
                        'WPScan:Stage','Fresh hardware position is unavailable.');
                    assert(strcmp(s.reference,obj.Hardware.stageReference),'WPScan:Frame', ...
                        'Stage reference changed. Regenerate the manifest and job.');
                    obj.StageReference=s.reference; obj.StageSession=s.session; obj.StageValid=true;
                    obj.StageManual=isfield(s,'manualAllowed') && s.manualAllowed;
                    obj.StageReceived=tic;
                    p=[s.x;s.y;s.z;double(s.moving)]; prefix='Hardware';
                end
                if numel(p)~=4 || any(~isfinite(p)), error('WPScan:Stage','Invalid stage reply.'); end
                obj.StagePending=false;
                position=p(1:3).';
                if ~isempty(obj.Hardware)
                    position=(position-reshape(obj.Hardware.stageOffset,1,3))./reshape(obj.Hardware.stageScale,1,3);
                end
                setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',position);
                obj.App.StagePositionLabel.Text=sprintf('%s XYZ: %.3f, %.3f, %.3f µm',prefix,p(1:3));
                obj.update();
            catch err
                configureCallback(obj.Stage,'off'); obj.Stage=[]; obj.StagePending=false;
                obj.StageValid=false; obj.update();
                setappdata(obj.App.UIFigure,'WPSimulatedStagePosition',nan(1,3));
                obj.App.StagePositionLabel.Tooltip=err.message;
            end
        end
        function requireHardware(obj)
            if isempty(obj.Hardware), return; end
            s=obj.Client.Snapshot;
            assert(obj.Client.Connected && isfield(s,'mode') && strcmp(s.mode,'hardware'), ...
                'WPScan:Mode','Connect to a hardware scan controller.');
            assert(obj.StageValid && ~isempty(obj.StageReceived) && toc(obj.StageReceived)<1 && ...
                strcmp(obj.StageReference,obj.Hardware.stageReference), ...
                'WPScan:Frame','Live stage reference differs from the hardware manifest. Regenerate the manifest and job.');
        end
        function openStage(obj)
            if isgraphics(obj.StagePanel), figure(obj.StagePanel); return; end
            obj.StagePanel=uifigure('Name','WayPoint stage','Position',[200 200 540 200]);
            g=uigridlayout(obj.StagePanel,[4 3]);
            label=uilabel(g,'Text','Absolute controller coordinates (µm)'); label.Layout.Column=[1 3];
            for k=1:3
                name=char('X'+k-1);
                uilabel(g,'Text',name);
            end
            for k=1:3
                name=char('X'+k-1);
                obj.StageControls.(name)=uieditfield(g,'numeric','Tag',['WPStage' name]);
                p=getappdata(obj.App.UIFigure,'WPSimulatedStagePosition');
                if numel(p)==3 && all(isfinite(p))
                    obj.StageControls.(name).Value=p(k)*obj.Hardware.stageScale(k)+obj.Hardware.stageOffset(k);
                end
            end
            obj.StageControls.Go=uibutton(g,'Text','Move XYZ','Enable','off', ...
                'ButtonPushedFcn',@(~,~)obj.act(@()obj.moveStage()));
            obj.StageControls.Status=uilabel(g,'Text','','WordWrap','on');
            obj.StageControls.Status.Layout.Column=[2 3];
            obj.update();
        end
        function moveStage(obj)
            obj.requireHardware();
            state=obj.Client.Snapshot.state;
            assert(any(strcmp(state,{'Idle','Completed','Cancelled','Faulted','Paused'})) && ...
                ~obj.Client.Pending && obj.StageManual && ~obj.StagePending, ...
                'WPScan:Stage','Fresh manual stage authority is unavailable.');
            p=[obj.StageControls.X.Value obj.StageControls.Y.Value obj.StageControls.Z.Value];
            validateattributes(p,{'numeric'},{'finite','real','numel',3});
            request=struct('v',1,'op','jog','session',obj.StageSession,'reference',obj.StageReference, ...
                'axes','xyz','x',p(1),'y',p(2),'z',p(3));
            obj.StageOperation='jog'; obj.StagePending=true; obj.StageManual=false; obj.StageTime=tic;
            obj.update();
            writeline(obj.Stage,jsonencode(request));
        end
    end
end
function value=onoff(condition)
    if condition, value='on'; else, value='off'; end
end
