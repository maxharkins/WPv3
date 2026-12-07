function panel = wpDesignAblationPanel(root, win, app, design, connected, bg, fg, checkpoint)
% Shared ablation recipe and inline run controls for the Design workspace.
scene = design.hScene;
defaults = struct('Zoom',1.3,'DeepFirst',true,'BeamWaist',0.8,'BeamOverlap',0);
advanced = getpref('WayPointDesign','Ablation',defaults);
plan = [];  % Current object during preview or playback.
objectIndex = 1;
completedBeforeObject = 0;
selected = 0;
selectionKey = [];
running = false;
paused = false;
cancelled = false;
tile = 1;
frame = 1;
completed = 0;
estimate = 0;
started = NaT;
previewKey = [0 0];
simulator = [];

settings = uigridlayout(root,[13 2]);
settings.Layout.Row=1; settings.Layout.Column=3;
settings.BackgroundColor=bg;
settings.RowHeight={20,24,20,25,25,25,20,25,25,25,25,25,25};
settings.ColumnWidth={'1x',76};
settings.RowSpacing=5;
titleRow(settings,1,'Ablation Settings');
selection = titleRow(settings,2,'Default scan settings');
selection.FontSize = 13;
selection.FontColor = [.78 .82 .83];
titleRow(settings,3,'Laser exposure');
speed = field(settings,4,'Scan speed (mm/s)',80,[realmin Inf]);
settings.RowHeight=[settings.RowHeight {25}];
dti=field(settings,5,'DTI at 500 nm (ms)',.00625,[0 Inf]);
dti.Editable='off';dti.ValueChangedFcn=[];
dti.Tooltip='Dwell time index at 500 nm: 0.5 / scan speed (mm/s), in milliseconds.';
dtiLabel=findobj(settings,'Text','DTI at 500 nm (ms)');
dtiLabel.FontSize=10;dtiLabel.WordWrap='on';settings.RowHeight{5}=34;
power = field(settings,6,'Power (%)',20 * ~connected,[0 100]);
powerReading=uilabel(settings,'FontColor',fg,'HorizontalAlignment','right');
powerReading.Layout.Row=7;powerReading.Layout.Column=2;
objectiveLabel=uilabel(settings,'Text','Objective power (mW)','FontColor',fg);
objectiveLabel.Layout.Row=7;objectiveLabel.Layout.Column=1;
titleRow(settings,8,'Resolution and depth');
xy = field(settings,9,'XY resolution (µm)',.8,[.001 Inf]);
zStep = field(settings,10,'Z interval (µm)',2,[0.001 Inf]);
[zA,zALabel] = field(settings,11,'Z bound A (µm)',0,[-Inf Inf]);
[zB,zBLabel] = field(settings,12,'Z bound B (µm)',0,[-Inf Inf]);
[diameter,diameterLabel] = field(settings,13,'Diameter (µm)',30,[0.01 Inf]);
overlap = field(settings,14,'Tile overlap (µm)',10,[0 Inf]);
zA.Tag='DesignObjectZA';zB.Tag='DesignObjectZB';diameter.Tag='DesignChannelDiameter';
zStepLabel = findobj(settings,'Type','uilabel','Text','Z interval (µm)');
inputs = [speed,power,xy,zStep,zA,zB,diameter,overlap];
if isempty(design.DefaultScanSettings)
    design.DefaultScanSettings = readRecipe();
end

run = uigridlayout(root,[5 1]);
run.Layout.Row=2;run.Layout.Column=3;run.BackgroundColor=bg;
run.RowHeight={20,27,7,'1x',17};run.RowSpacing=4;run.Padding=[8 3 8 4];
titleRow(run,1,'Ablation');
buttons = uigridlayout(run,[1 3]);
buttons.Padding=[0 0 0 0];buttons.BackgroundColor=bg;
sliceButton = uibutton(buttons,'Text','Slice','Tag','DesignSlice','ButtonPushedFcn',@slice);
startButton = uibutton(buttons,'Text','Start','Tag','DesignAblationStart','Enable','off','ButtonPushedFcn',@startPause);
cancelButton = uibutton(buttons,'Text','Cancel','Enable','off','ButtonPushedFcn',@(~,~)requestCancel());
progress = uigauge(run,'linear','Limits',[0 1],'MajorTicks',[],'MinorTicks',[]);
progress.Layout.Row=3;progress.Layout.Column=1;
details = uigridlayout(run,[1 2]);
details.Layout.Row=4;details.Layout.Column=1;details.BackgroundColor=bg;
details.Padding=[0 0 0 0];details.ColumnWidth={'1x',85};
timeLabel = uilabel(details,'FontColor',fg,'FontSize',11,'WordWrap','on');
wave = uiaxes(details,'Color',bg,'Visible','off','HitTest','off','PickableParts','none');
wave.Toolbar.Visible='off';disableDefaultInteractivity(wave);hold(wave,'on');axis(wave,'equal');
wave.PositionConstraint='innerposition';
box = line(wave,NaN,NaN,'Color',[.72 .72 .72],'PickableParts','none');
trace = line(wave,NaN,NaN,'Color',[.25 .8 .8],'PickableParts','none');
counts = uilabel(run,'FontColor',fg,'FontSize',11);counts.Layout.Row=5;counts.Layout.Column=1;
panel=struct('Select',@selectObject,'Advanced',@openAdvanced,'RefreshPower',@refreshPower, ...
    'Running',@isRunning,'Cancel',@requestCancel,'Dispose',@dispose,'DefaultRecipe',@()design.DefaultScanSettings);
selectObject(0);
if design.PlanIsCurrent
    estimate = design.hScanPlan.Duration_s;
    selectPreparedObject(1);
    startButton.Enable = 'on';
end
updateDetails();

    function h=titleRow(parent,row,value)
        h=uilabel(parent,'Text',value,'FontWeight','bold','FontColor',fg);
        h.Layout.Row=row; n=numel(parent.ColumnWidth); if n>1,h.Layout.Column=[1 n];else,h.Layout.Column=1;end
    end

    function [h,label]=field(parent,row,name,value,bounds)
        label=uilabel(parent,'Text',name,'FontColor',fg);
        label.Layout.Row=row;label.Layout.Column=1;
        h=uieditfield(parent,'numeric','Value',value,'Limits',bounds,'ValueChangedFcn',@edit);
        h.Layout.Row=row;h.Layout.Column=2;
    end

    function selectObject(index)
        if running,return;end
        if ~design.PlanIsCurrent, invalidatePreview(); end
        selected=index;
        kind='';
        if index>0,kind=scene.Objects{index}.Kind;end
        planar=ismember(kind,{'circle','polygon'});
        channel=strcmp(kind,'channel');
        mesh=strcmp(kind,'mesh');
        zA.Visible=onOff(planar||channel||mesh);zALabel.Visible=zA.Visible;
        zB.Visible=onOff(planar||channel);zBLabel.Visible=zB.Visible;
        diameter.Visible=onOff(channel);diameterLabel.Visible=diameter.Visible;
        if planar
            zStepLabel.Text='Z step (µm)';
            zALabel.Text='Z bound A (µm)';zBLabel.Text='Z bound B (µm)';
        else
            zStepLabel.Text='Z interval (µm)';
            if channel,zALabel.Text='Z at A (µm)';zBLabel.Text='Z at B (µm)';end
            if mesh,zALabel.Text='Min Z (µm)';end
        end
        if index > 0
            name = scene.Objects{index}.Name;
            selection.Text = sprintf('%d. %s',index,name);
            selection.Tooltip = sprintf('%s · %d of %d in scan order',name,index,numel(scene.Objects));
            if ~isempty(scene.scanGroup(index))
                selection.Text = [selection.Text '  (grouped)'];
            end
        else
            selection.Text = 'Default scan settings';
            selection.Tooltip = '';
        end
        recipe = scene.scanSettings(index,design.DefaultScanSettings);
        speed.Value=recipe.ScanSpeed_mm_s;
        dti.Value=.5/speed.Value;
        power.Value = recipe.Power_pct;
        xy.Value=recipe.XYResolution_um;
        zStep.Value = recipe.ZStep_um;
        overlap.Value = recipe.TileOverlap_um;
        refreshPower();
        key=[index scene.Revision];
        if index>0 && ~isequal(key,selectionKey)
            object=scene.Objects{index};
            if planar
                zA.Value=object.ZRange(1);zB.Value=object.ZRange(2);
            elseif channel
                zA.Value=object.Points(1,3);zB.Value=object.Points(2,3);
                diameter.Value=object.Diameter;
            elseif mesh
                zA.Value=min(object.Points(:,3));
            end
        end
        selectionKey=key;
    end

    function recipe = readRecipe()
        recipe = struct('ScanSpeed_mm_s',speed.Value,'Power_pct',power.Value, ...
            'XYResolution_um',xy.Value,'ZStep_um',zStep.Value,'TileOverlap_um',overlap.Value);
        recipe=wpDesignScanRecipe(recipe);
    end

    function edit(src,~)
        if running, return; end
        dti.Value=.5/speed.Value;
        if selected > 0
            checkpoint();
            if any(src==[zA,zB,diameter])
                object = scene.Objects{selected};
                switch object.Kind
                    case 'channel'
                        object.Points(:,3) = [zA.Value;zB.Value];
                        object.Diameter = diameter.Value;
                    case {'circle','polygon'}
                        object.ZRange = sort([zA.Value,zB.Value]);
                        if strcmp(object.Kind,'circle'), object.Points(3)=mean(object.ZRange); end
                    case 'mesh'
                        object.Points(:,3) = object.Points(:,3)+(zA.Value-min(object.Points(:,3)));
                end
                scene.Objects{selected} = object;
                scene.touch();
            else
                scene.setScanSettings(selected,readRecipe());
            end
            refresh = getappdata(win,'Refresh');
            if ~isempty(refresh), refresh(); end
        else
            design.DefaultScanSettings = readRecipe();
            scene.touch();
        end
        invalidatePreview();
        refreshPower();
    end

    function refreshPower()
        cal=[];
        if connected && isfield(app.Settings,'PockelsCalibration')
            cal=app.Settings.PockelsCalibration;
        elseif ~connected
            cal=getappdata(win,'PockelsCalibration');
        end
        powerReading.Text='—';
        if isstruct(cal)&&isfield(cal,'percentToPowerObjective_mW')
            mw=cal.percentToPowerObjective_mW(power.Value);
            if isfinite(mw)&&mw>=0
                powerReading.Text=sprintf('%.1f',mw);powerReading.Tooltip='Calibrated objective power';return;
            end
        end
        powerReading.Tooltip='Load a Pockels calibration to convert percent to mW.';

    end

    function invalidatePreview()
        plan=[];estimate=0;started=NaT;completed=0;previewKey=[0 0];
        startButton.Enable='off';progress.Value=0;
        set(box,'XData',NaN,'YData',NaN);set(trace,'XData',NaN,'YData',NaN);
        updateDetails();
    end

    function slice(~,~)
        if running, return; end
        design.clearPlan();
        invalidatePreview();
        try
            design.prepare(design.DefaultScanSettings,advanced);
            estimate = design.hScanPlan.Duration_s;
            selectPreparedObject(1);
            startButton.Enable='on';
            updateDetails();
        catch ME
            design.clearPlan();
            invalidatePreview();
            uialert(win,ME.message,'Slice');
        end
    end

    function selectPreparedObject(index)
        objectIndex = index;
        plan = design.hScanPlan.Objects{index};
        tile=1;frame=1;completed=0;previewKey=[0 0];
        showWaveform();
    end

    function startPause(~,~)
        if running
            paused=~paused;
            if connected,wpSetChannelPaused(app,paused);end
            if paused,startButton.Text='Resume';else,startButton.Text='Pause';end
            return;
        end
        if ~design.PlanIsCurrent, invalidatePreview(); return; end
        queue = design.hScanPlan.Objects;
        if connected
            zeroPower = find(cellfun(@(part)part.Config.Power_pct<=0,queue),1);
            if ~isempty(zeroPower)
                uialert(win,sprintf('Set power above zero for object %d (%s) and slice again.', ...
                    zeroPower,queue{zeroPower}.DesignObject.Name),'Ablation');
                return;
            end
            if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)
                uialert(win,'A WayPoint scan is already active.','Ablation');
                return;
            end
        end
        if connected
            try
                snapshot=struct('Kind','Design queue','Scene',scene.snapshot(), ...
                    'PreparedQueue',design.hScanPlan,'DefaultRecipe',design.DefaultScanSettings, ...
                    'AdvancedSettings',advanced,'AppSettings',app.Settings, ...
                    'MATLABVersion',version,'Computer',computer);
                snapshot.DTI500nm_ms=cellfun(@(part).5/part.Config.ScanSpeed_mm_s,queue);
                files=wpSaveScanSnapshot(snapshot,'design-queue');
                setappdata(win,'DesignLastRunSnapshot',files);
            catch ME
                uialert(win,sprintf('Scan parameters could not be saved. Scan was not started.\n%s',ME.message),'Ablation');
                return;
            end
        end
        running=true;paused=false;cancelled=false;completedBeforeObject=0;
        design.beginRun();
        started=datetime('now','Format','h:mm a');
        startButton.Text='Pause';cancelButton.Enable='on';sliceButton.Enable='off';
        set(inputs,'Enable','off');progress.Value=0;
        selectPreparedObject(1);
        design.setRunStatus(1,'Running');
        updateDetails();
        if ~connected
            simulator=timer('ExecutionMode','fixedSpacing','Period',.22,'BusyMode','drop','TimerFcn',@simulate);
            start(simulator);return;
        end
        setappdata(app.UIFigure,'WPStageScanActive',true);
        runGuard = onCleanup(@finishConnectedRun); %#ok<NASGU>
        app.isCancelled=false;wpSetChannelPaused(app,false);
        try
            for index = 1:numel(queue)
                if isCancelled(), break; end
                selectPreparedObject(index);
                design.setRunStatus(index,'Running');
                wpRunChannelPlan(app,plan,@isCancelled,@report,true,@activeWaveform);
                design.setRunStatus(index,'Completed');
                completedBeforeObject = completedBeforeObject + plan.Strokes;
                updateProgress(0);
            end
        catch ME
            if strcmp(ME.identifier,'WPChannel:Cancelled')
                design.setRunStatus(objectIndex,'Cancelled');
            else
                design.setRunStatus(objectIndex,'Failed');
                if isgraphics(win),uialert(win,ME.message,'Ablation');end
            end
        end
    end

    function finishConnectedRun()
        if isvalid(app) && isgraphics(app.UIFigure)
            setappdata(app.UIFigure,'WPStageScanActive',false);
        end
        finish();
    end

    function simulate(~,~)
        if ~isgraphics(win),dispose();return;end
        if paused,return;end
        current=wpChannelLayerPaths(plan.Tiles(tile),frame,isContour());
        completed=completed+numel(current);
        updateProgress(completed);
        if frame<numel(plan.Tiles(tile).Z)
            frame=frame+1;
        elseif tile<numel(plan.Tiles)
            tile=tile+1;frame=1;
        else
            design.setRunStatus(objectIndex,'Completed');
            completedBeforeObject = completedBeforeObject + plan.Strokes;
            if objectIndex == numel(design.hScanPlan.Objects)
                finish();return;
            end
            selectPreparedObject(objectIndex+1);
            design.setRunStatus(objectIndex,'Running');
        end
        showWaveform();updateDetails();
    end

    function updateProgress(objectStrokes)
        total = sum(cellfun(@(part)part.Strokes,design.hScanPlan.Objects));
        progress.Value = min(1,(completedBeforeObject+objectStrokes)/max(1,total));
    end

    function report(record)
        if ~isgraphics(win),return;end
        if record.tile>0 && record.layer>0 && ~strcmp(record.status,'Preparing waveforms')
            tile=record.tile;frame=record.layer;
        end
        updateProgress(record.completedStrokes);updateDetails();
    end

    function activeWaveform(currentTile,currentFrame,stroke)
        if ~isgraphics(win),return;end
        tile=currentTile;frame=currentFrame;
        showWaveform(stroke);updateDetails();
        drawnow limitrate nocallbacks;
    end

    function showWaveform(stroke)
        if nargin<1,stroke=0;end
        if isequal(previewKey,[tile frame stroke]),return;end
        previewKey=[tile frame stroke];
        paths=wpChannelLayerPaths(plan.Tiles(tile),frame,isContour());
        if stroke>0,paths=paths(stroke);end
        portions=cellfun(@(p)[p;NaN NaN],paths,'UniformOutput',false);
        points=vertcat(portions{:});
        if isempty(points),points=[NaN NaN];end
        half=(min(plan.Config.FOV_um,1000)-10)/2;
        wave.XLim=[-1 1]*half*1.04;wave.YLim=wave.XLim;
        set(box,'XData',half*[-1 1 1 -1 -1],'YData',half*[-1 -1 1 1 -1]);
        set(trace,'XData',points(:,1),'YData',points(:,2));
    end

    function tf=isContour()
        tf=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
    end

    function updateDetails()
        if isempty(plan)
            timeLabel.Text='';counts.Text='';
            if ~isempty(design.hScanPlan), counts.Text='Needs re-slice'; end
            return;
        end
        counts.Text=sprintf('Object %d/%d · %s · Tile %d/%d · Z %d/%d', ...
            objectIndex,numel(design.hScanPlan.Objects),design.RunStatus{objectIndex}, ...
            tile,numel(plan.Tiles),frame,numel(plan.Tiles(tile).Z));
        if isnat(started)
            timeLabel.Text=['Duration: ' durationText(estimate)];
        else
            ending=started+seconds(estimate);
            timeLabel.Text=sprintf('Started: %s\nEnding: %s\nDuration: %s', ...
                char(started),char(ending),durationText(estimate));
        end
    end

    function tf = isCancelled()
        tf = cancelled || (connected && (~isvalid(app) || app.isCancelled));
    end

    function requestCancel()
        cancelled=true;
        if running && ~connected
            design.setRunStatus(objectIndex,'Cancelled');
            finish();
        end
    end

    function finish()
        dispose();running=false;paused=false;
        if connected && isvalid(app),wpSetChannelPaused(app,false);end
        if ~isgraphics(win),return;end
        startButton.Text='Start';cancelButton.Enable='off';sliceButton.Enable='on';set(inputs,'Enable','on');
        if ~design.PlanIsCurrent, invalidatePreview(); else, updateDetails(); end
    end

    function dispose()
        if ~isempty(simulator)&&isvalid(simulator),stop(simulator);delete(simulator);end
        simulator=[];
    end

    function tf=isRunning(),tf=running;end

    function openAdvanced()
        if running,return;end
        pos=win.Position;
        popup=uifigure('Name','Advanced Settings','WindowStyle','modal','Color',bg, ...
            'Position',[pos(1:2)+(pos(3:4)-[420 270])/2 420 270]);
        grid=uigridlayout(popup,[5 2]);grid.BackgroundColor=bg;grid.ColumnWidth={'1x',170};
        grid.RowHeight={24,30,30,30,32};
        titleRow(grid,1,'Ablation');
        zoomField=field(grid,2,'Zoom',advanced.Zoom,[1 16]);zoomField.ValueChangedFcn=[];
        label=uilabel(grid,'Text','Start Z stack','FontColor',fg);label.Layout.Row=3;label.Layout.Column=1;
        direction=uidropdown(grid,'Items',{'Deep to shallow','Shallow to deep'},'ItemsData',[1 0],'Value',double(advanced.DeepFirst));
        direction.Layout.Row=3;direction.Layout.Column=2;
        uibutton(grid,'Text','Reset defaults','ButtonPushedFcn',@(~,~)resetAdvanced());
        actions=uigridlayout(grid,[1 2]);actions.Padding=[0 0 0 0];actions.BackgroundColor=bg;
        uibutton(actions,'Text','Cancel','ButtonPushedFcn',@(~,~)delete(popup));
        uibutton(actions,'Text','Save','ButtonPushedFcn',@(~,~)saveAdvanced());
        function resetAdvanced()
            zoomField.Value=defaults.Zoom;direction.Value=defaults.DeepFirst;
        end
        function saveAdvanced()
            next=advanced;next.Zoom=zoomField.Value;next.DeepFirst=logical(direction.Value);
            setpref('WayPointDesign','Ablation',next);advanced=next;
            scene.touch();
            delete(popup);
            selectObject(selected);
        end
    end
end

function value=onOff(tf)
if tf,value='on';else,value='off';end
end

function out=durationText(value)
if value>=3600
    minutes=floor(value/60);
    out=sprintf('%d hr %d min',floor(minutes/60),mod(minutes,60));
else
    out=wpFormatDuration(value);
end
end
