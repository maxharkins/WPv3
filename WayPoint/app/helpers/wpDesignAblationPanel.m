function panel = wpDesignAblationPanel(root, win, app, design, connected, bg, fg, checkpoint)
% Shared ablation recipe and inline run controls for the Design workspace.
scene = design.hScene;
defaults = struct('Zoom',1.3,'DeepFirst',true,'BeamWaist',0.8,'BeamOverlap',0);
advanced = getpref('WayPointDesign','Ablation',defaults);
saveScanFiles = getpref('WayPointDesign','SaveScanFiles',false);
plan = [];  % Current object during preview or playback.
objectIndex = 1;
completedBeforeObject = 0;
selected = 0;
selectionKey = [];
running = false;
preparing = false;
starting = false;
slicing = false;
paused = false;
cancelled = false;
tile = 1;
frame = 1;
completed = 0;
estimate = 0;
speedEstimatePlan = [];
speedEstimateRevision = -1;
speedEstimateAvailable = false;
started = NaT;
runInfo=wpAblationRunState([],'Not started');
if ~isempty(app)&&isgraphics(app.UIFigure)
    prior=getappdata(app.UIFigure,'WPDesignLastRun');
    if isstruct(prior)&&all(isfield(prior,fieldnames(runInfo)))&&any(strcmp(prior.State,{'Completed','Cancelled','Failed'})),runInfo=prior;end
end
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
speed.Tag='DesignScanSpeed';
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
meshAnchor=uidropdown(settings,'Items',{'Min Z','Max Z'},'ItemsData',{'min','max'}, ...
    'Value','min','Tag','DesignMeshAnchorChoice','ValueChangedFcn',@changeMeshAnchor,'Visible','off');
meshAnchor.Layout.Row=12;meshAnchor.Layout.Column=2;
meshMode=uidropdown(settings,'Items',{'Filled volume','Contours only'},'ItemsData',[1 0], ...
    'Value',0,'Tag','DesignMeshMode','ValueChangedFcn',@edit,'Visible','off');
meshMode.Layout.Row=13;meshMode.Layout.Column=2;
meshSetup=uibutton(settings,'Text','Mesh setup...','Tag','DesignMeshSetup', ...
    'ButtonPushedFcn',@editMesh,'Visible','off');
meshSetup.Layout.Row=15;meshSetup.Layout.Column=[1 2];
settings.RowHeight=[settings.RowHeight {30}];
zA.Tag='DesignObjectZA';zB.Tag='DesignObjectZB';diameter.Tag='DesignChannelDiameter';
zStepLabel = findobj(settings,'Type','uilabel','Text','Z interval (µm)');
inputs = [speed,power,xy,zStep,zA,zB,diameter,overlap];
if isempty(design.DefaultScanSettings)
    design.DefaultScanSettings = readRecipe();
end
run = uigridlayout(root,[5 1]);
run.Layout.Row=2;run.Layout.Column=3;run.BackgroundColor=bg;
run.RowHeight={32,29,8,'1x',32};run.RowSpacing=4;run.Padding=[8 3 8 4];
runStatus=uilabel(run,'Text','NOT STARTED','Tag','DesignRunState', ...
    'FontWeight','bold','FontSize',15,'FontColor',fg,'WordWrap','on');
runStatus.Layout.Row=1;runStatus.Layout.Column=1;
buttons = uigridlayout(run,[1 3]);
buttons.Layout.Row=2;buttons.Layout.Column=1;
buttons.Padding=[0 0 0 0];buttons.BackgroundColor=bg;
sliceButton = uibutton(buttons,'Text','Slice','Tag','DesignSlice','ButtonPushedFcn',@slice);
startButton = uibutton(buttons,'Text','Start','Tag','DesignAblationStart','Enable','off','ButtonPushedFcn',@startPause);
cancelButton = uibutton(buttons,'Text','Cancel','Enable','off','ButtonPushedFcn',@(~,~)requestCancel());
progress = uigauge(run,'linear','Limits',[0 1],'MajorTicks',[],'MinorTicks',[],'Tag','DesignRunProgressBar');
progress.Layout.Row=3;progress.Layout.Column=1;
details = uigridlayout(run,[1 2]);
details.Layout.Row=4;details.Layout.Column=1;details.BackgroundColor=bg;
details.Padding=[0 0 0 0];details.ColumnWidth={'1x',85};
timeLabel = uilabel(details,'FontColor',fg,'FontSize',11,'WordWrap','on','Tag','DesignRunTimes');
timeLabel.Layout.Row=1;timeLabel.Layout.Column=1;
wave = uiaxes(details,'Color',bg,'Visible','off','HitTest','off','PickableParts','none');
wave.Layout.Row=1;wave.Layout.Column=2;
wave.Toolbar.Visible='off';disableDefaultInteractivity(wave);hold(wave,'on');axis(wave,'equal');
wave.PositionConstraint='innerposition';
box = line(wave,NaN,NaN,'Color',[.72 .72 .72],'PickableParts','none');
trace = line(wave,NaN,NaN,'Color',[.25 .8 .8],'PickableParts','none');
counts = uieditfield(run,'text','Editable','off','BackgroundColor',bg,'FontColor',fg,'FontSize',11,'Tag','DesignRunCounts');counts.Layout.Row=5;counts.Layout.Column=1;
run.ColumnWidth={'1x'};
panel=struct('Select',@selectObject,'Advanced',@openAdvanced,'RefreshPower',@refreshPower, ...
    'Running',@isRunning,'Cancel',@requestCancel,'Dispose',@dispose,'DefaultRecipe',@()design.DefaultScanSettings, ...
    'SaveScanpath',@saveScanpath,'ImportScanpath',@importScanpath,'MoveScanpath',@moveScanpath);
selectObject(0);
if design.PlanIsCurrent
    estimate = design.hScanPlan.Duration_s;
    speedEstimatePlan=design.hScanPlan;speedEstimateRevision=scene.Revision;
    selectPreparedObject(1);
    startButton.Enable = 'on';
end
setRunState(runInfo.State,runInfo.Message);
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
        zB.Visible=onOff(planar||channel);zBLabel.Visible=onOff(planar||channel||mesh);
        meshAnchor.Visible=onOff(mesh);meshMode.Visible=onOff(mesh);meshSetup.Visible=onOff(mesh);
        diameter.Visible=onOff(channel);diameterLabel.Visible=onOff(channel||mesh);
        if planar
            zStepLabel.Text='Z step (µm)';
            zALabel.Text='Z bound A (µm)';zBLabel.Text='Z bound B (µm)';
        else
            zStepLabel.Text='Z interval (µm)';
            if channel,zALabel.Text='Z at A (µm)';zBLabel.Text='Z at B (µm)';end
            if mesh
                if isempty(selectionKey)||selectionKey(1)~=index,meshAnchor.Value='min';end
                zBLabel.Text='Z anchor';diameterLabel.Text='Mesh slicing';
                if strcmp(meshAnchor.Value,'min'),zALabel.Text='Min Z (um)';else,zALabel.Text='Max Z (um)';end
            else,diameterLabel.Text='Diameter (um)';end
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
                if strcmp(meshAnchor.Value,'min'),zA.Value=min(object.Points(:,3));else,zA.Value=max(object.Points(:,3));end
                meshMode.Value=double(isfield(object,'FillEnabled')&&object.FillEnabled);
            end
        end
        selectionKey=key;
    end

    function changeMeshAnchor(~,~)
        if selected<=0||running,return;end
        o=scene.Objects{selected};if ~strcmp(o.Kind,'mesh'),return;end
        if strcmp(meshAnchor.Value,'min')
            zA.Value=min(o.Points(:,3));zALabel.Text='Min Z (µm)';
        else
            zA.Value=max(o.Points(:,3));zALabel.Text='Max Z (µm)';
        end
    end

    function editMesh(~,~)
        if selected<=0||running,return;end
        o=scene.Objects{selected};if ~strcmp(o.Kind,'mesh'),return;end
        center=(min(o.Points,[],1)+max(o.Points,[],1))/2;
        fill=isfield(o,'FillEnabled')&&o.FillEnabled;
        [points,fill,accepted]=wpDesignMeshDialog(o.Points,o.Faces,o.Name,center(1:2),zA.Value,fill,meshAnchor.Value);
        if ~accepted,return;end
        checkpoint();scene.Objects{selected}.Points=points;
        scene.setMeshFill(selected,fill);
        refresh=getappdata(win,'Refresh');if ~isempty(refresh),refresh();end
        invalidatePreview();
    end

    function recipe = readRecipe()
        recipe = struct('ScanSpeed_mm_s',speed.Value,'Power_pct',power.Value, ...
            'XYResolution_um',xy.Value,'ZStep_um',zStep.Value,'TileOverlap_um',overlap.Value);
        recipe=wpDesignScanRecipe(recipe);
    end

    function edit(src,~)
        if running, return; end
        executionOnly=(isequal(src,speed)||isequal(src,power))&&design.PlanIsCurrent;
        canEstimateSpeed=isequal(src,speed)&&~isempty(speedEstimatePlan)&& ...
            speedEstimateRevision==scene.Revision&& ...
            isequaln(speedEstimatePlan.ObjectiveCalibration,wpObjectiveProfile())&& ...
            all(cellfun(@(part)isfield(part,'DesignObject')&&strcmp(part.DesignObject.Kind,'channel'),speedEstimatePlan.Objects));
        dti.Value=.5/speed.Value;
        if selected > 0
            checkpoint();
            if isequal(src,meshMode)
                scene.setMeshFill(selected,logical(meshMode.Value));
            elseif any(src==[zA,zB,diameter])
                object = scene.Objects{selected};
                switch object.Kind
                    case 'channel'
                        object.Points(:,3) = [zA.Value;zB.Value];
                        object.Diameter = diameter.Value;
                    case {'circle','polygon'}
                        object.ZRange = sort([zA.Value,zB.Value]);
                        if strcmp(object.Kind,'circle'), object.Points(3)=mean(object.ZRange); end
                    case 'mesh'
                        center=(min(object.Points,[],1)+max(object.Points,[],1))/2;
                        object.Points=wpPlaceDesignMesh(object.Points,center(1:2),meshAnchor.Value,zA.Value);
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
        if executionOnly&&design.updateExecutionSettings()
            activatePreparedScanpath();refreshPower();return;
        end
        invalidatePreview();
        if canEstimateSpeed
            estimate=0;
            for k=1:numel(speedEstimatePlan.Objects)
                part=speedEstimatePlan.Objects{k};
                recipe=scene.scanSettings(k,design.DefaultScanSettings);
                previous=part.Estimate;
                connector=0;
                if isfield(previous,'ConnectorTraversal_s'),connector=previous.ConnectorTraversal_s;end
                traversal=(previous.Traversal_s-connector)*part.Config.ScanSpeed_mm_s/recipe.ScanSpeed_mm_s+connector;
                estimate=estimate+mean(previous.AblationRange_s)-previous.Traversal_s+traversal;
            end
            speedEstimateRevision=scene.Revision;speedEstimateAvailable=true;
            if any(strcmp(runInfo.State,{'Completed','Cancelled','Failed'}))
                runInfo=wpAblationRunState([],'Needs slice');
                setRunState('Needs slice','Slice the current settings before starting.');
            end
            updateDetails();
        end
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
        speedEstimateAvailable=false;
        startButton.Enable='off';
        if ~any(strcmp(runInfo.State,{'Completed','Cancelled','Failed'}))
            setRunState('Needs slice','Slice the current settings before starting.');progress.Value=0;
        end
        set(box,'XData',NaN,'YData',NaN);set(trace,'XData',NaN,'YData',NaN);
        updateDetails();
    end

    function slice(~,~)
        if running||slicing, return; end
        slicing=true;sliceButton.Text='Slicing...';sliceButton.Enable='off';
        sliceGuard=onCleanup(@finishSlice); %#ok<NASGU>
        design.clearPlan();
        invalidatePreview();
        try
            design.prepare(design.DefaultScanSettings,advanced);
            estimate = design.hScanPlan.Duration_s;
            speedEstimatePlan=design.hScanPlan;speedEstimateRevision=scene.Revision;
            selectPreparedObject(1);
            startButton.Enable='on';
            runInfo=wpAblationRunState([],'Ready');setRunState('Ready','Click Start to begin preparation.');
            updateDetails();
        catch ME
            design.clearPlan();
            invalidatePreview();
            uialert(win,ME.message,'Slice');
        end
    end

    function activatePreparedScanpath()
        estimate=design.hScanPlan.Duration_s;
        speedEstimatePlan=design.hScanPlan;speedEstimateRevision=scene.Revision;
        speedEstimateAvailable=false;started=NaT;completed=0;completedBeforeObject=0;
        selectPreparedObject(1);startButton.Enable='on';
        runInfo=wpAblationRunState([],'Ready');
        setRunState('Ready','Prepared geometry ready; waveforms will use the current execution settings.');
        progress.Value=0;updateDetails();
    end

    function saveScanpath()
        if running||slicing||starting,return;end
        assert(design.PlanIsCurrent,'WPScan:Stale','Slice the current scene before saving a scanpath.');
        [file,folder]=uiputfile('*.mat','Save prepared scanpath','WayPoint_scanpath.mat');
        if isequal(file,0),return;end
        design.saveScanpath(fullfile(folder,file));
    end

    function importScanpath()
        if running||slicing||starting,return;end
        [file,folder]=uigetfile('*.mat','Import prepared scanpath (replaces scene)');
        if isequal(file,0),return;end
        checkpoint();design.loadScanpath(fullfile(folder,file));
        select=getappdata(win,'Select');if ~isempty(select),select(0);end
        selectObject(0);activatePreparedScanpath();
    end

    function moveScanpath()
        if running||slicing||starting,return;end
        assert(design.PlanIsCurrent,'WPScan:Stale','Prepare or import a scanpath before moving it.');
        answer=inputdlg({'X offset (um)','Y offset (um)','Z offset (um)'}, ...
            'Move prepared scanpath',[1 40],{'0','0','0'});
        if isempty(answer),return;end
        offset=str2double(answer).';
        validateattributes(offset,{'numeric'},{'size',[1 3],'finite','real'});
        checkpoint();design.translateScanpath(offset);
        refresh=getappdata(win,'Refresh');if ~isempty(refresh),refresh();end
        selectObject(selected);activatePreparedScanpath();
    end

    function finishSlice()
        slicing=false;
        if isgraphics(sliceButton),sliceButton.Text='Slice';sliceButton.Enable='on';end
    end

    function selectPreparedObject(index)
        objectIndex = index;
        plan = design.hScanPlan.Objects{index};
        tile=1;frame=1;completed=0;previewKey=[0 0];
        showWaveform();
    end

    function startPause(~,~)
        if starting,return;end
        if running
            if preparing,return;end
            if connected,paused=~logical(app.isPaused);else,paused=~paused;end
            if connected,wpSetChannelPaused(app,paused);end
            if paused
                startButton.Text='Resume';
                if connected,setRunState('Pause requested','Waiting for a blanked boundary.');else,setRunState('Paused','Simulation paused.');end
            else
                startButton.Text='Pause';
                if connected,setRunState('Resuming','Waiting for boundary checks.');else,setRunState('Running','Simulation running.');end
            end
            updateDetails();
            return;
        end
        if ~design.PlanIsCurrent, invalidatePreview(); return; end
        queue = design.hScanPlan.Objects;
        if connected
            zeroPower = find(cellfun(@(part)part.Config.Power_pct<=0,queue),1);
            if ~isempty(zeroPower)
                uialert(win,sprintf('Set power above zero for object %d (%s) before starting.', ...
                    zeroPower,queue{zeroPower}.DesignObject.Name),'Ablation');
                return;
            end
            if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)
                uialert(win,'A WayPoint scan is already active.','Ablation');
                return;
            end
        end
        runInfo=wpAblationRunState([],'Not started');
        runInfo.TotalStrokes=sum(cellfun(@(part)part.Strokes,queue));
        if saveScanFiles
            setRunState('Preparing','Saving parameters and building waveforms; playback has not started.');
        else
            setRunState('Preparing','Building temporary waveform cache; scan file logging is off. Playback has not started.');
        end
        updateDetails();
        starting=true;startButton.Text='Preparing...';startButton.Enable='off';
        counts.Value='Preparing scan parameters...';
        entryGuard=onCleanup(@releaseStart); %#ok<NASGU>
        if connected && saveScanFiles
            try
                snapshot=struct('Kind','Design queue','Scene',scene.snapshot(), ...
                    'PreparedQueue',design.hScanPlan,'DefaultRecipe',design.DefaultScanSettings, ...
                    'AdvancedSettings',advanced,'AppSettings',app.Settings, ...
                    'MATLABVersion',version,'Computer',computer);
                snapshot.DTI500nm_ms=cellfun(@(part).5/part.Config.ScanSpeed_mm_s,queue);
                files=wpSaveScanSnapshot(snapshot,'design-queue');
                setappdata(win,'DesignLastRunSnapshot',files);
            catch ME
                setRunState('Failed',ME.message);updateDetails();
                uialert(win,sprintf('Scan parameters could not be saved. Scan was not started.\n%s',ME.message),'Ablation');
                return;
            end
        end
        running=true;paused=false;cancelled=false;completedBeforeObject=0;
        design.beginRun();
        started=NaT;
        startButton.Text='Pause';cancelButton.Enable='on';sliceButton.Enable='off';
        preparing=connected;
        if preparing,startButton.Text='Preparing...';startButton.Enable='off';else,startButton.Enable='on';end
        set(inputs,'Enable','off');meshAnchor.Enable='off';meshMode.Enable='off';meshSetup.Enable='off';progress.Value=0;
        selectPreparedObject(1);
        design.setRunStatus(1,'Running');
        updateDetails();
        clear entryGuard;
        if ~connected
            setRunState('Running','Simulation running; no hardware exposure.');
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
                design.setRunStatus(objectIndex,'Cancelled');setRunState('Cancelled',ME.message);
            else
                design.setRunStatus(objectIndex,'Failed');setRunState('Failed',ME.message);
                fprintf(2,'[WP ablation details] %s\n',getReport(ME,'extended','hyperlinks','off'));
                if isgraphics(win),uialert(win,ME.message,'Ablation');end
            end
        end
    end

    function finishConnectedRun()
        if ~any(strcmp(runInfo.State,{'Completed','Cancelled','Failed'}))
            if all(strcmp(design.RunStatus,'Completed'))
                setRunState('Completed','All objects finished; exposure playback has ended.');
            elseif cancelled||(isvalid(app)&&app.isCancelled)
                setRunState('Cancelled','Stopped before the queue completed.');
            else
                setRunState('Failed','Interrupted before the queue completed.');
            end
        end
        if isvalid(app) && isgraphics(app.UIFigure)
            setappdata(app.UIFigure,'WPStageScanActive',false);
        end
        finish();
    end

    function releaseStart()
        starting=false;
        if ~running&&isgraphics(win)
            if strcmp(runInfo.State,'Preparing'),setRunState('Failed','Preparation was interrupted before playback started.');updateDetails();end
            startButton.Text='Start';
            if design.PlanIsCurrent,startButton.Enable='on';end
        end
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
                setRunState('Completed','All simulated objects finished.');finish();return;
            end
            selectPreparedObject(objectIndex+1);
            design.setRunStatus(objectIndex,'Running');
        end
        showWaveform();updateDetails();
    end

    function updateProgress(objectStrokes)
        completed=objectStrokes;
        runInfo.CompletedStrokes=min(runInfo.TotalStrokes,completedBeforeObject+completed);
        total = sum(cellfun(@(part)part.Strokes,design.hScanPlan.Objects));
        progress.Value = min(1,(completedBeforeObject+objectStrokes)/max(1,total));
    end

    function report(record)
        if ~isgraphics(win),return;end
        if strcmp(record.status,'Playback ready')
            preparing=false;startButton.Text='Pause';startButton.Enable='on';
            setRunState('Running','Scan workflow started: positioning and exposure playback.');
        elseif any(strcmp(record.status,{'Paused','Resuming','Running'}))
            setRunState(record.status,'');
        elseif strcmp(record.status,'Preparing snapshot')
            setRunState('Preparing',record.message);updateDetails();
        elseif strcmp(record.status,'Preparing waveforms')
            setRunState('Preparing','Building waveforms; next playback has not started.');
        end
        if record.tile>0 && record.layer>0 && ~strcmp(record.status,'Preparing waveforms')
            tile=record.tile;frame=record.layer;
        end
        updateProgress(record.completedStrokes);updateDetails();
    end

    function activeWaveform(currentTile,currentFrame,stroke)
        if ~isgraphics(win),return;end
        tile=currentTile;frame=currentFrame;
        if strcmp(runInfo.State,'Resuming'),setRunState('Running','Positioning and exposure playback.');end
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
        half=plan.Config.FOV_um/2;
        wave.XLim=[-1 1]*half*1.04;wave.YLim=wave.XLim;
        set(box,'XData',half*[-1 1 1 -1 -1],'YData',half*[-1 -1 1 1 -1]);
        set(trace,'XData',points(:,1),'YData',points(:,2));
    end

    function tf=isContour()
        tf=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
    end

    function setRunState(state,message)
        previous=runInfo.State;
        runInfo=wpAblationRunState(runInfo,state,message);
        if strcmp(state,'Running'),started=runInfo.StartedAt;end
        if ~isempty(design.hScanPlan)&&running
            runInfo.CompletedStrokes=min(runInfo.TotalStrokes,completedBeforeObject+completed);
        end
        caption=upper(state);
        if ~connected&&any(strcmp(state,{'Running','Paused','Completed','Cancelled','Failed'})),caption=['SIMULATION: ' caption];end
        runStatus.Text=caption;runStatus.Tooltip=message;
        switch state
            case 'Completed',runStatus.FontColor=[.35 1 .45];
            case {'Failed','Cancelled'},runStatus.FontColor=[1 .45 .35];
            case {'Preparing','Pause requested','Paused','Resuming','Cancelling'},runStatus.FontColor=[1 .8 .3];
            case 'Running',runStatus.FontColor=[.25 .85 1];
            otherwise,runStatus.FontColor=fg;
        end
        setappdata(win,'DesignRunInfo',runInfo);
        if any(strcmp(state,{'Completed','Cancelled','Failed'}))
            setappdata(win,'DesignLastRun',runInfo);
            if ~isempty(app)&&isgraphics(app.UIFigure),setappdata(app.UIFigure,'WPDesignLastRun',runInfo);end
        end
        if ~strcmp(previous,state)
            fprintf('[WP ablation] %s | %s\n',caption,message);
        end
        drawnow limitrate nocallbacks;
    end

    function updateDetails()
        terminal=any(strcmp(runInfo.State,{'Completed','Cancelled','Failed'}));
        if isempty(plan)&&~terminal
            if speedEstimateAvailable
                timeLabel.Text=['Estimated duration: ' durationText(estimate) ' (slice to apply)'];
            else,timeLabel.Text='';end
            counts.Value='';return;
        end
        if terminal
            counts.Value=sprintf('%s | %d/%d strokes finished',runInfo.State,runInfo.CompletedStrokes,runInfo.TotalStrokes);
        elseif ~isempty(plan)
            counts.Value=sprintf('Obj %d/%d  Tile %d/%d  Z %d/%d | %.0f%%', ...
                objectIndex,numel(design.hScanPlan.Objects),tile,numel(plan.Tiles), ...
                frame,numel(plan.Tiles(tile).Z),100*progress.Value);
        end
        if isnat(runInfo.StartedAt)
            if terminal
                timeLabel.Text=sprintf('Playback did not start\nEnded: %s',timeText(runInfo.EndedAt));
            elseif strcmp(runInfo.State,'Preparing')
                timeLabel.Text=sprintf('Preparing since %s\nPlayback has not started',timeText(runInfo.RequestedAt));
            else
                timeLabel.Text=['Estimated duration: ' durationText(estimate)];
            end
        elseif terminal
            timeLabel.Text=sprintf('Started: %s\nEnded: %s\nElapsed: %s', ...
                timeText(runInfo.StartedAt),timeText(runInfo.EndedAt),durationText(seconds(runInfo.EndedAt-runInfo.StartedAt)));
        else
            timeLabel.Text=sprintf('Started: %s\nElapsed: %s\nEstimated duration: %s', ...
                timeText(runInfo.StartedAt),durationText(seconds(datetime('now')-runInfo.StartedAt)),durationText(estimate));
        end
        setappdata(win,'DesignRunInfo',runInfo);
    end

    function value=timeText(time)
        if isnat(time),value='--';else,time.Format='HH:mm:ss';value=char(time);end
    end

    function tf = isCancelled()
        tf = cancelled || (connected && (~isvalid(app) || app.isCancelled));
    end

    function requestCancel()
        cancelled=true;
        if running,setRunState('Cancelling','Waiting for a safe boundary.');updateDetails();end
        if running && ~connected
            design.setRunStatus(objectIndex,'Cancelled');setRunState('Cancelled','Simulation cancelled.');
            finish();
        end
    end

    function finish()
        dispose();running=false;paused=false;preparing=false;
        if connected && isvalid(app),wpSetChannelPaused(app,false);end
        if ~isgraphics(win),return;end
        startButton.Text='Start';cancelButton.Enable='off';sliceButton.Enable='on';set(inputs,'Enable','on');
        meshAnchor.Enable='on';meshMode.Enable='on';meshSetup.Enable='on';
        if strcmp(runInfo.State,'Completed'),progress.Value=1;end
        if ~design.PlanIsCurrent, invalidatePreview(); else, startButton.Enable='on';updateDetails(); end
        if strcmp(runInfo.State,'Completed')
            title='Scan completed';if ~connected,title='Simulation completed';end
            uialert(win,sprintf('%s\nStarted: %s\nEnded: %s',runInfo.Message,timeText(runInfo.StartedAt),timeText(runInfo.EndedAt)), ...
                title,'Icon','success','Modal',false);
            beep;
        end
    end

    function dispose()
        if ~isempty(simulator)&&isvalid(simulator),stop(simulator);delete(simulator);end
        simulator=[];
    end

    function tf=isRunning(),tf=running;end

    function openAdvanced()
        if running,return;end
        pos=win.Position;
        popup=uifigure('Name','Advanced Settings','Tag','WPObjectiveSettings','WindowStyle','modal','Color',bg, ...
            'Position',[pos(1:2)+(pos(3:4)-[650 480])/2 650 480]);
        grid=uigridlayout(popup,[10 2]);grid.BackgroundColor=bg;grid.ColumnWidth={'1x',170};
        grid.RowHeight={24,30,30,30,30,68,54,30,30,32};
        titleRow(grid,1,'Ablation');
        zoomField=field(grid,2,'Requested ablation zoom',advanced.Zoom,[1 Inf]);zoomField.ValueChangedFcn=@(~,~)updateOpticalStatus();
        zoomField.Tag='WPAblationRequestedZoom';
        label=uilabel(grid,'Text','Start Z stack','FontColor',fg);label.Layout.Row=3;label.Layout.Column=1;
        direction=uidropdown(grid,'Items',{'Deep to shallow','Shallow to deep'},'ItemsData',[1 0],'Value',double(advanced.DeepFirst));
        direction.Layout.Row=3;direction.Layout.Column=2;
        [current,profiles]=wpObjectiveProfile();
        label=uilabel(grid,'Text','Objective','FontColor',fg);label.Layout.Row=4;label.Layout.Column=1;
        objective=uidropdown(grid,'Items',{profiles.Name},'ItemsData',{profiles.Id},'Value',current.Id);
        objective.Tag='WPObjectiveSelector';
        objective.Layout.Row=4;objective.Layout.Column=2;
        minZoom=field(grid,5,'Minimum ablation zoom (this objective)',current.AblationMinZoom,[1 Inf]);
        minZoom.Tag='WPAblationMinZoom';
        minZoom.ValueChangedFcn=@(~,~)updateOpticalStatus();
        minZoom.Tooltip='Use only the central field: effective ablation zoom is the larger of requested zoom and this cutoff. Saved separately for each objective; 1 adds no restriction.';
        status=uilabel(grid,'Text','','WordWrap','on','FontColor',fg);status.Layout.Row=6;status.Layout.Column=[1 2];
        status.Tag='WPAblationFieldStatus';
        note=uilabel(grid,'Text','Imaging keeps its own zoom. Smaller ablation fields are tiled automatically. Choose the cutoff from observed field quality; this does not correct aberrations.','WordWrap','on','FontColor',fg);
        note.Layout.Row=7;note.Layout.Column=[1 2];
        objective.ValueChangedFcn=@(~,~)objectiveStatus();objectiveStatus();
        resetButton=uibutton(grid,'Text','Reset defaults','ButtonPushedFcn',@(~,~)resetAdvanced());
        resetButton.Layout.Row=8;resetButton.Layout.Column=[1 2];
        logging=uicheckbox(grid,'Text','Save scanpaths, waveforms and run logs to disk','Value',saveScanFiles,'FontColor',fg,'Tag','WPSaveScanFiles');
        logging.Layout.Row=9;logging.Layout.Column=[1 2];
        logging.Tooltip='Preparation always finishes before playback. Off skips scan snapshots and run log files; live progress remains available.';
        actions=uigridlayout(grid,[1 2]);actions.Layout.Row=10;actions.Layout.Column=[1 2];actions.Padding=[0 0 0 0];actions.BackgroundColor=bg;
        uibutton(actions,'Text','Cancel','ButtonPushedFcn',@(~,~)delete(popup));
        uibutton(actions,'Text','Save','ButtonPushedFcn',@(~,~)saveAdvanced());
        function objectiveStatus()
            profile=wpObjectiveProfile(objective.Value);
            minZoom.Value=profile.AblationMinZoom;
            updateOpticalStatus();
        end
        function updateOpticalStatus()
            profile=wpObjectiveProfile(objective.Value);
            if isempty(profile.Coefficient_um)
                status.Text='Uncalibrated: measurements required before this objective can be saved.';
            else
                effectiveZoom=max(zoomField.Value,minZoom.Value);
                status.Text=sprintf('FOV = %.8g / zoom (um). Ablation: zoom %.4g, %.1f um per side; cutoff field %.1f um per side.', ...
                    profile.Coefficient_um,effectiveZoom,profile.Coefficient_um/effectiveZoom,profile.Coefficient_um/minZoom.Value);
            end
        end
        function resetAdvanced()
            zoomField.Value=defaults.Zoom;direction.Value=defaults.DeepFirst;minZoom.Value=1;
            logging.Value=false;
            updateOpticalStatus();
        end
        function saveAdvanced()
            profile=wpObjectiveProfile(objective.Value);
            if isempty(profile.Coefficient_um)
                uialert(popup,'Add the measured calibration before selecting this objective.','Objective not calibrated');return;
            end
            if connected && (~strcmpi(app.hSI.acqState,'idle') || isequal(getappdata(app.UIFigure,'WPStageScanActive'),true))
                uialert(popup,'Stop acquisition before changing optical settings.','Acquisition active');return;
            end
            key=matlab.lang.makeValidName(['AblationMinZoom_' profile.Id]);
            setpref('WayPoint',key,minZoom.Value);
            setpref('WayPoint','ObjectiveId',profile.Id);
            profile=wpObjectiveProfile();
            if ~isempty(app)
                app.Settings.ObjectiveCalibration=profile;
                app.Settings.FOVSize_um=zoom2microns(app.Settings.ZoomFactor);
                app.hStage=app.hStage.UpdateStagePlot(app);
            end
            design.clearPlan();
            next=advanced;next.Zoom=zoomField.Value;next.DeepFirst=logical(direction.Value);
            setpref('WayPointDesign','Ablation',next);advanced=next;
            saveScanFiles=logical(logging.Value);setpref('WayPointDesign','SaveScanFiles',saveScanFiles);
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
    seconds=ceil(value);
    out=sprintf('%d hr %d min %d s',floor(seconds/3600),mod(floor(seconds/60),60),mod(seconds,60));
else
    out=wpFormatDuration(value);
end
end
