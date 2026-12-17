classdef WPStageController < handle
    % UI/lifetime adapter; physical XY is kept only in App.Stage.
    properties (Access=private)
        App
        Transport=[]
        Listeners={}
        ClockTimer=[]
        Panel=[]
        PanelListener=[]
        PanelClosing=false
        Controls=struct()
        Marker=[]
        LastMarkerState=[]
        LastOptics={}
        MarkerFOV=[]
        Closing=false
    end
    methods
        function obj=WPStageController(app)
            obj.App=app;
            app.Stage=VirtualStage(@(~) error('WPStage:NotConfigured','Configure the XY worker connection.'),'StartTimer',false);
            obj.listen();
            app.StagePositionLabel.Layout.Column=[1 3];
            menu=uicontextmenu(app.UIFigure);
            uimenu(menu,'Text','XY stage controls...','MenuSelectedFcn',@(~,~)obj.open());
            app.StagePositionLabel.ContextMenu=menu;
            tool=uipushtool(app.MainToolbar,'Tooltip','XY stage connection and movement', ...
                'ClickedCallback',@(~,~)obj.open(),'Tag','WPStageTool');
            icon=ones(16,16,3); icon(8:9,:,:)=0.25; icon(:,8:9,:)=0.25; tool.CData=icon;
            app.CancelScanButton.ButtonPushedFcn=@(~,~)obj.cancel();
            app.StartScanButton.ButtonPushedFcn=@(~,~)obj.startScan();
            app.SliceButton.ButtonPushedFcn=@(~,~)obj.prepare();
            obj.ClockTimer=timer('ExecutionMode','fixedSpacing','Period',0.2, ...
                'BusyMode','drop','TimerFcn',@(~,~)obj.update());
            start(obj.ClockTimer); obj.update();
        end
        function delete(obj)
            if obj.Closing, return; end
            obj.Closing=true;
            if ~isempty(obj.ClockTimer), stop(obj.ClockTimer); delete(obj.ClockTimer); end
            try
                obj.App.isCancelled=true; obj.App.isPaused=false;
            catch
                % AppBase may already be tearing down its properties.
            end
            try
                wpStopZ(obj.App);
            catch err
                warning('WPZ:StopUnconfirmed','Z stop could not be confirmed during close: %s',err.message);
            end
            try
                if isa(obj.App.Stage,'VirtualStage') && isvalid(obj.App.Stage)
                    obj.App.Stage.stop(); obj.App.Stage.service();
                end
            catch
            end
            obj.clearListeners();
            if ~isempty(obj.Transport), delete(obj.Transport);
            elseif isa(obj.App.Stage,'VirtualStage') && isvalid(obj.App.Stage), delete(obj.App.Stage); end
            if isgraphics(obj.Panel), delete(obj.Panel); end
            if isgraphics(obj.Marker), delete(obj.Marker); end
        end
        function open(obj)
            if ~isvalid(obj) || obj.Closing || ~isvalid(obj.App) || ~isgraphics(obj.App.UIFigure), return; end
            if isgraphics(obj.Panel), figure(obj.Panel); return; end
            obj.PanelClosing=false; obj.Controls=struct();
            obj.Panel=uifigure('Name','WayPoint stage','Position',[200 200 620 420], ...
                'CloseRequestFcn',@(~,~)obj.closePanel());
            panel=obj.Panel;
            obj.PanelListener=addlistener(panel,'ObjectBeingDestroyed',@(~,~)obj.forgetPanel(panel));
            g=uigridlayout(obj.Panel,[9 6]);
            g.RowHeight={30,30,42,30,30,30,30,30,'1x'};
            uilabel(g,'Text','Worker port');
            obj.Controls.Port=uieditfield(g,'numeric','Limits',[1 65535], ...
                'RoundFractionalValues','on','Value',obj.App.Config.Stage.Port);
            uilabel(g,'Text','Local token');
            obj.Controls.Token=uieditfield(g,'text','Value',obj.App.Config.Stage.Token);
            obj.Controls.Token.Layout.Column=[4 6];
            obj.Controls.Connect=uibutton(g,'Text','Connect','ButtonPushedFcn',@(~,~)obj.act(@()obj.connect()));
            obj.Controls.Connect.Layout.Row=2; obj.Controls.Connect.Layout.Column=[1 2];
            obj.Controls.Disconnect=uibutton(g,'Text','Disconnect','ButtonPushedFcn',@(~,~)obj.act(@()obj.App.Stage.disconnect()));
            obj.Controls.Disconnect.Layout.Row=2; obj.Controls.Disconnect.Layout.Column=[3 4];
            obj.Controls.Stop=uibutton(g,'Text','Stop XY','ButtonPushedFcn',@(~,~)obj.cancel());
            obj.Controls.Stop.Layout.Row=2; obj.Controls.Stop.Layout.Column=[5 6];
            obj.Controls.Status=uilabel(g,'Text','','WordWrap','on');
            obj.Controls.Status.Layout.Row=3; obj.Controls.Status.Layout.Column=[1 6];
            label=uilabel(g,'Text','Jog step (µm)'); label.Layout.Row=4; label.Layout.Column=[1 2];
            obj.Controls.Step=uieditfield(g,'numeric','Limits',[0.001 Inf],'Value',5);
            obj.Controls.Step.Layout.Row=4; obj.Controls.Step.Layout.Column=3;
            directions={'left','right','backward','forward','up','down'};
            captions={'X −','X +','Y −','Y +','Z − (SI)','Z + (SI)'};
            for k=1:6
                direction=directions{k};
                button=uibutton(g,'Text',captions{k},'ButtonPushedFcn', ...
                    @(~,~)obj.act(@()moveButtonPressed(obj.App,direction,obj.Controls.Step.Value)));
                button.Layout.Row=5; button.Layout.Column=k;
                obj.Controls.(['Jog' num2str(k)])=button;
            end
            label=uilabel(g,'Text','User X / Y (µm)'); label.Layout.Row=6; label.Layout.Column=[1 2];
            obj.Controls.X=uieditfield(g,'numeric'); obj.Controls.X.Layout.Row=6; obj.Controls.X.Layout.Column=3;
            obj.Controls.Y=uieditfield(g,'numeric'); obj.Controls.Y.Layout.Row=6; obj.Controls.Y.Layout.Column=4;
            obj.Controls.Go=uibutton(g,'Text','Move XY','ButtonPushedFcn', ...
                @(~,~)obj.act(@()moveStage(obj.App,[obj.Controls.X.Value obj.Controls.Y.Value])));
            obj.Controls.Go.Layout.Row=6; obj.Controls.Go.Layout.Column=[5 6];
            obj.Controls.Origin=uibutton(g,'Text','Set user origin','ButtonPushedFcn',@(~,~)obj.act(@()obj.App.Stage.setOrigin()));
            obj.Controls.Origin.Layout.Row=7; obj.Controls.Origin.Layout.Column=[1 3];
            obj.Controls.Reset=uibutton(g,'Text','Use controller origin','ButtonPushedFcn',@(~,~)obj.act(@()obj.App.Stage.resetOrigin()));
            obj.Controls.Reset.Layout.Row=7; obj.Controls.Reset.Layout.Column=[4 6];
            label=uilabel(g,'Text','XY: external Micro-Manager worker. Z: ScanImage only.');
            label.Layout.Row=8; label.Layout.Column=[1 6];
            obj.Controls.Error=uitextarea(g,'Value',{''},'Editable','off');
            obj.Controls.Error.Layout.Row=9; obj.Controls.Error.Layout.Column=[1 6];
            obj.update();
        end
        function update(obj)
            if ~isvalid(obj) || obj.Closing || ~isvalid(obj.App) || ~isgraphics(obj.App.UIFigure) || ...
                    strcmp(obj.App.UIFigure.BeingDeleted,'on'), return; end
            stage=obj.App.Stage; p=wpReadStagePosition(obj.App);
            stale=''; if ~stage.PositionValid, stale=' (last known / invalid)'; end
            text=sprintf('XY %s / %s | X %.3f  Y %.3f µm%s | Z %.3f µm (ScanImage)', ...
                stage.ConnectionState,stage.MotionState,p(1),p(2),stale,p(3));
            obj.App.StagePositionLabel.Text=text;
            running=obj.running();
            [canStart,startReason]=wpScanStartAvailability(obj.App);
            obj.App.StartScanButton.Enable=onoff(canStart);
            obj.App.StartScanButton.Tooltip=startReason;
            obj.App.SliceButton.Enable=onoff(~running);
            zMoving=false;
            if isappdata(obj.App.UIFigure,'WPZController')
                z=getappdata(obj.App.UIFigure,'WPZController');
                if ~isempty(z) && isvalid(z)
                    zState=z.Motor.getMoveState();
                    zMoving=zState.Moving || zState.PendingID~=0 || ~zState.StopConfirmed;
                end
            end
            obj.App.CancelScanButton.Enable=onoff(running || stage.IsMoving || zMoving);
            if obj.panelReady(obj.Panel) && isfield(obj.Controls,'Error')
                panel=obj.Panel;
                obj.setPanelValue(panel,'Status','Text',text);
                obj.setPanelValue(panel,'Connect','Enable',onoff(~running));
                obj.setPanelValue(panel,'Disconnect','Enable',onoff(~running));
                obj.setPanelValue(panel,'Go','Enable',onoff(stage.IsReady && ~running));
                for k=1:4
                    obj.setPanelValue(panel,['Jog' num2str(k)],'Enable',onoff(stage.IsReady && ~running));
                end
                for k=5:6
                    obj.setPanelValue(panel,['Jog' num2str(k)],'Enable',onoff(~isempty(obj.App.hSI) && ~running));
                end
                obj.setPanelValue(panel,'Origin','Enable',onoff(stage.PositionValid && ~running));
                obj.setPanelValue(panel,'Reset','Enable',onoff(stage.PositionValid && ~running));
                errorText='';
                if isstruct(stage.LastError) && isfield(stage.LastError,'Message')
                    errorText=stage.LastError.Message;
                    if isfield(stage.LastError,'Code')
                        errorText=sprintf('%s: %s',stage.LastError.Code,errorText);
                    end
                end
                if isstruct(stage.LastMoveResult) && ~strcmp(stage.LastMoveResult.Status,'Succeeded')
                    errorText=sprintf('%s\n%s: %s',errorText,stage.LastMoveResult.Status,stage.LastMoveResult.Code);
                end
                newValue=cellstr(splitlines(string(errorText)));
                obj.setPanelValue(panel,'Error','Value',newValue);
            end
            if stage.PositionValid && isgraphics(obj.App.SceneAxes)
                optics={obj.App.Config.ObjectiveId,obj.App.Config.Imaging.Zoom};
                if ~isequal(optics,obj.LastOptics)
                    profile=wpObjectiveProfile(optics{1});
                    obj.MarkerFOV=profile.Coefficient_um/optics{2};
                    obj.LastOptics=optics;
                end
                fov=obj.MarkerFOV;
                if isempty(fov), return; end
                markerState=[p(1:2) fov];
                if isempty(obj.Marker) || ~isgraphics(obj.Marker)
                    obj.Marker=rectangle(obj.App.SceneAxes,'Position', ...
                        [p(1:2)-fov/2 fov fov],'EdgeColor',[0.1 0.5 0.1], ...
                        'LineWidth',1.5,'Tag','WPStagePosition','HitTest','off');
                    obj.LastMarkerState=markerState;
                elseif ~isequal(obj.LastMarkerState,markerState)
                    obj.Marker.Position=[p(1:2)-fov/2 fov fov];
                    obj.LastMarkerState=markerState;
                end
                if strcmp(obj.Marker.Visible,'off'), obj.Marker.Visible='on'; end
            elseif ~isempty(obj.Marker) && isgraphics(obj.Marker) && strcmp(obj.Marker.Visible,'on')
                obj.Marker.Visible='off';
            end
        end
    end
    methods (Access=private)
        function yes=panelReady(obj,panel)
            yes=isvalid(obj) && ~obj.Closing && ~obj.PanelClosing && ...
                ~isempty(panel) && isgraphics(panel) && isequal(obj.Panel,panel) && ...
                strcmp(panel.BeingDeleted,'off');
        end
        function setPanelValue(obj,panel,name,property,value)
            if ~obj.panelReady(panel) || ~isfield(obj.Controls,name), return; end
            control=obj.Controls.(name);
            if ~isgraphics(control) || strcmp(control.BeingDeleted,'on'), return; end
            try
                if ~isequaln(control.(property),value), control.(property)=value; end
            catch err
                % A graphics property callback can close the panel between
                % validation and access. Ignore only that teardown case.
                if ~obj.panelReady(panel) || ~isgraphics(control) || strcmp(control.BeingDeleted,'on'), return; end
                rethrow(err);
            end
        end
        function closePanel(obj)
            panel=obj.Panel;
            obj.forgetPanel(panel); % detach before MATLAB destroys children
            if isgraphics(panel), delete(panel); end
        end
        function forgetPanel(obj,panel)
            if ~isvalid(obj) || ~isequal(obj.Panel,panel), return; end
            obj.PanelClosing=true; obj.Controls=struct(); obj.Panel=[];
            obj.PanelListener=[];
        end
        function listen(obj)
            obj.Listeners={addlistener(obj.App.Stage,'StateChanged',@(~,~)obj.update()), ...
                addlistener(obj.App.Stage,'CommandFinished',@(~,~)obj.update())};
        end
        function clearListeners(obj)
            for k=1:numel(obj.Listeners), delete(obj.Listeners{k}); end
            obj.Listeners={};
        end
        function connect(obj)
            if ~obj.panelReady(obj.Panel), return; end
            if obj.running(), error('WPStage:ScanRunning','Cannot reconnect during a scan.'); end
            port=obj.Controls.Port.Value; token=obj.Controls.Token.Value;
            if ~isempty(obj.Transport) && obj.App.Config.Stage.Port==port && strcmp(obj.App.Config.Stage.Token,token)
                obj.App.Stage.connect(); return;
            end
            if obj.App.Stage.IsMoving, error('WPStage:Moving','Stop XY before changing the connection.'); end
            replacement=VirtualStageTransport(port,token);
            obj.clearListeners();
            if ~isempty(obj.Transport), delete(obj.Transport); else, delete(obj.App.Stage); end
            obj.Transport=replacement; obj.App.Stage=replacement.Stage;
            obj.App.Config.Stage=struct('Port',port,'Token',token);
            obj.listen(); obj.App.Stage.connect();
        end
        function cancel(obj)
            obj.App.isCancelled=true; obj.App.isPaused=false;
            if ~isempty(obj.Transport), obj.App.Stage.stop(); end
            try
                wpStopZ(obj.App);
            catch err
                warning('WPZ:StopUnconfirmed','Z stop could not be confirmed: %s',err.message);
            end
        end
        function yes=running(obj)
            yes=isappdata(obj.App.UIFigure,'WPScanRunning') && getappdata(obj.App.UIFigure,'WPScanRunning');
        end
        function act(obj,f)
            try
                wpAssertManualMotionAllowed(obj.App);
                f();
            catch err
                if isvalid(obj) && isvalid(obj.App) && isgraphics(obj.App.UIFigure)
                    uialert(obj.App.UIFigure,err.message,'Stage');
                end
            end
            if isvalid(obj), obj.update(); end
        end
        function prepare(obj), obj.act(@()wpPrepareScanPlan(obj.App)); end
        function startScan(obj), obj.act(@()startScanMapping(obj.App)); end
    end
end
function value=onoff(yes)
    if yes, value='on'; else, value='off'; end
end
