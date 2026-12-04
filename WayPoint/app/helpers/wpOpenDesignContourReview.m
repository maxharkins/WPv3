function win=wpOpenDesignContourReview(app,scene,index,runPlan,overlapUm,saveOverlap)
% Frozen object geometry with editable exposure recipe, preview, explicit run.
    if nargin<4||isempty(runPlan),runPlan=@wpRunChannelPlan;end
    if nargin<5,overlapUm=15;end
    if nargin<6,saveOverlap=@(~)[];end
    scene.ensureCircleStyles();
    connected=~isempty(app);frozen=WPDesignScene;frozen.Objects=scene.Objects(index);
    objectLabel=frozen.Objects{1}.Name;
    if numel(index)>1,objectLabel=sprintf('%d objects',numel(index));end
    win=uifigure('Name',['Ablation | ' objectLabel],'Position',[160 100 1050 760]);
    root=uigridlayout(win,[1 2]);root.ColumnWidth={260,'1x'};
    panel=uigridlayout(root,[15 2]);panel.ColumnWidth={'1x',105};
    panel.RowHeight={28,28,28,28,28,28,28,28,28,38,38,38,48,'1x',28};
    ax=uiaxes(root);hold(ax,'on');grid(ax,'on');axis(ax,'equal');view(ax,3);ax.ZDir='reverse';
    xlabel(ax,'X (µm)');ylabel(ax,'Y (µm)');zlabel(ax,'Z (µm)');
    plan=[];cancel=false;setappdata(win,'Running',false);setappdata(win,'CloseRequested',false);
    step=field(1,'Z step (µm)',setting('QuantFactorZ_um',5),[.001 1e6]);
    waist=field(2,'Beam diameter (µm)',setting('BeamWaistDiameter_um',.8),[.001 1000]);
    overlap=field(3,'Beam overlap (%)',20,[0 90]);
    dwell=field(4,'Dwell (ms)',setting('PixelDwellTime_ms',.01),[.0001 10000]);
    power=field(5,'Power (%)',setting('Power_pct',0),[0 100]);
    [ablationFOV,zoom]=wpAblationFOV();
    fov=field(6,'Galvo FOV (µm)',ablationFOV,[10.01 1e6]);
    fov.Editable='off';
    fov.Tooltip='Calibrated side length of the galvo field at ScanImage zoom 1.3. The planner leaves a 5 µm margin on each side.';
    tileOverlap=field(7,'Tile overlap (µm)',overlapUm,[0 Inf]);
    tileOverlap.Tooltip='Minimum shared width between adjacent usable tile fields. Each path is assigned to one tile.';
    tileOverlap.ValueChangedFcn=@changeOverlap;
    timing=uicheckbox(panel,'Text','Legacy software beam timing','Value',true,'ValueChangedFcn',@(~,~)invalidate());
    timing.Layout.Row=8;timing.Layout.Column=[1 2];
    timing.Tooltip='Allow software timing for separate beam and galvo AO devices. Travel is prepositioned with the beam off.';
    style='Contour only · no fill';o=frozen.Objects{1};isChannel=strcmp(o.Kind,'channel');
    if isChannel
        style='Volume fill · raster per Z layer';
    elseif strcmp(o.Kind,'polygon')&&isfield(o,'FillEnabled')&&o.FillEnabled
        style='Polygon raster fill';
    elseif strcmp(o.Kind,'circle')
        if o.FillEnabled&&o.StrokeEnabled,style='Fill + stroke';
        elseif o.FillEnabled,style='Fill';
        elseif o.StrokeEnabled&&o.StrokeWidth_um>0,style=sprintf('Stroke · %g µm',o.StrokeWidth_um);
        end
    end
    if numel(index)>1,style=objectLabel;end
    label=uilabel(panel,'Text',style);label.Layout.Row=9;label.Layout.Column=[1 2];
    preview=uibutton(panel,'Text','Preview path','ButtonPushedFcn',@(~,~)previewPlan());preview.Layout.Row=10;preview.Layout.Column=[1 2];
    start=uibutton(panel,'Text','START ABLATION','Tag','DesignStartAblation','Enable','off','ButtonPushedFcn',@(~,~)startRun());start.Layout.Row=11;start.Layout.Column=[1 2];
    pauseButton=uibutton(panel,'Text','Pause','Enable','off','ButtonPushedFcn',@(~,~)togglePause());pauseButton.Layout.Row=12;
    cancelButton=uibutton(panel,'Text','Cancel','Enable','off','ButtonPushedFcn',@(~,~)requestCancel());cancelButton.Layout.Row=12;cancelButton.Layout.Column=2;
    status=uilabel(panel,'Text','Preview the path, then start.','WordWrap','on');status.Layout.Row=14;status.Layout.Column=[1 2];
    if ~connected,status.Text='Offline · preview available';end
    note=uilabel(panel,'Text',sprintf('Ablation uses the zoom-%g galvo field.',zoom),'FontSize',11);note.Layout.Row=15;note.Layout.Column=[1 2];
    durationText='';
    duration=uilabel(panel,'Text','Preview the path to estimate duration.', ...
        'WordWrap','on','Tag','DesignAblationDuration');
    duration.Layout.Row=13;duration.Layout.Column=[1 2];
    controls=[step waist overlap dwell power fov tileOverlap timing preview];win.CloseRequestFcn=@closeWindow;
    setappdata(win,'Preview',@previewPlan);setappdata(win,'FrozenScene',frozen);
    setappdata(win,'SyncTileOverlap',@syncOverlap);
    function value=setting(key,fallback)
        value=fallback;
        if connected&&isfield(app.Settings,key)
            candidate=app.Settings.(key);
            if isnumeric(candidate)&&isscalar(candidate)&&isfinite(candidate)&&candidate>0,value=candidate;end
        end
    end
    function control=field(row,text,value,limits)
        l=uilabel(panel,'Text',text);l.Layout.Row=row;
        control=uieditfield(panel,'numeric','Value',value,'Limits',limits,'ValueChangedFcn',@(~,~)invalidate(),'Tag',sprintf('ContourField_%d',row));
        control.Layout.Row=row;control.Layout.Column=2;
    end
    function invalidate()
        if isappdata(win,'Plan'),rmappdata(win,'Plan');end
        duration.Text='Preview the path to estimate duration.';
        duration.Tooltip='';
        panel.RowHeight(13)={48};
        if ~getappdata(win,'Running'),plan=[];status.Text='Settings changed · preview again.';end
        start.Enable='off';
    end
    function syncOverlap(value)
        if value==overlapUm,return;end
        overlapUm=value;tileOverlap.Value=value;invalidate();
    end
    function changeOverlap(~,~)
        try
            validateattributes(tileOverlap.Value,{'numeric'},{'scalar','finite','>=',0,'<',fov.Value-10});
            saveOverlap(tileOverlap.Value);
            syncOverlap(tileOverlap.Value);
        catch ME
            tileOverlap.Value=overlapUm;uialert(win,ME.message,'Tile overlap');
        end
    end
    function previewPlan()
        try
            cfg=struct('ZStep_um',step.Value,'BeamWaist_um',waist.Value,'BeamOverlap',overlap.Value/100, ...
                'Dwell_s',dwell.Value/1000,'Power_pct',power.Value,'FOV_um',fov.Value,'Zoom',zoom, ...
                'TileOverlap_um',tileOverlap.Value,'AllowUnsyncedBeam',timing.Value);
            plan=wpBuildDesignScenePlan(frozen,cfg);
            cla(ax);hold(ax,'on');
            contour=isfield(plan,'BlankBetweenSegments')&&plan.BlankBetweenSegments;
            for t=1:numel(plan.Tiles)
                tile=plan.Tiles(t);
                layers=cell(numel(tile.Z),1);
                for z=1:numel(tile.Z)
                    paths=wpChannelLayerPaths(tile,z,contour);
                    xyz=cellfun(@(p)[p+tile.XY repmat(tile.Z(z),size(p,1),1);nan(1,3)], ...
                        paths,'UniformOutput',false);
                    layers{z}=vertcat(xyz{:});
                end
                xyz=vertcat(layers{:});
                plot3(ax,xyz(:,1),xyz(:,2),xyz(:,3),'Color',[0 .65 .7]);
            end
            axis(ax,'equal');title(ax,style);
            plan.Estimate=wpEstimateChannelTime(plan);
            durationText=sprintf('Estimated ablation time\n%s', ...
                wpFormatDuration(mean(plan.Estimate.AblationRange_s)));
            duration.Text=durationText;
            duration.Tooltip=plan.Estimate.Assumptions;
            panel.RowHeight(13)={48};
            setappdata(win,'Plan',plan);
            status.Text=sprintf('%d tiles · %d continuous scans · %.1f µm exposure path',numel(plan.Tiles),plan.Strokes,plan.ExposedLength_um);
            if connected,start.Enable='on';end
        catch ME
            invalidate();status.Text=ME.message;uialert(win,ME.message,'Ablation preview');
        end
    end
    function startRun()
        if isequal(getappdata(win,'Running'),true)||isempty(plan)||~connected,return;end
        if plan.Config.Power_pct<=0,uialert(win,'Set an ablation power above zero and preview again.','Power');return;end
        setappdata(win,'Running',true);cancel=false;set(controls,'Enable','off');start.Enable='off';pauseButton.Enable='on';cancelButton.Enable='on';
        guard=onCleanup(@()restoreContourReview(win,app,controls,start,pauseButton,cancelButton));
        app.isCancelled=false;wpSetChannelPaused(app,false);
        try
            status.Text='Ablation running…';
            started=datetime('now','TimeZone','local','Format','h:mm a');
            expectedEnd=started+seconds(mean(plan.Estimate.AblationRange_s));
            if dateshift(started,'start','day')~=dateshift(expectedEnd,'start','day')
                expectedEnd.Format='MMM d, h:mm a';
            end
            duration.Text=sprintf('%s\nStarted: %s\nExpected end: %s', ...
                durationText,lower(char(started)), ...
                replace(string(expectedEnd),["AM","PM"],["am","pm"]));
            panel.RowHeight(13)={88};
            result=runPlan(app,plan,@cancelled,@progress);setappdata(win,'Result',result);
            status.Text='Ablation complete.';
            if ~isappdata(win,'Plan'),status.Text='Ablation complete · preview again for the new settings.';end
        catch ME
            fprintf(2,'%s\n',getReport(ME,'extended','hyperlinks','off'));
            if isgraphics(win),status.Text=['Stopped: ' ME.message];end
        end
    end
    function tf=cancelled(),tf=cancel||~isgraphics(win)||~isvalid(app)||app.isCancelled;end
    function progress(r)
        if isgraphics(win),status.Text=sprintf('%s · continuous scan %d/%d',r.status,r.completedStrokes,plan.Strokes);end
        drawnow;
    end
    function togglePause()
        wpSetChannelPaused(app,~app.isPaused);
        if app.isPaused,pauseButton.Text='Resume';else,pauseButton.Text='Pause';end
    end
    function requestCancel(),cancel=true;status.Text='Stopping after current stroke…';end
    function closeWindow(~,~)
        if isequal(getappdata(win,'Running'),true),setappdata(win,'CloseRequested',true);requestCancel();else,delete(win);end
    end
end
function restoreContourReview(win,app,controls,start,pauseButton,cancelButton)
    if isvalid(app),wpSetChannelPaused(app,false);end
    if ~isgraphics(win),return;end
    setappdata(win,'Running',false);
    if getappdata(win,'CloseRequested'),delete(win);return;end
    set(controls,'Enable','on');pauseButton.Enable='off';pauseButton.Text='Pause';cancelButton.Enable='off';
    if isappdata(win,'Plan'),start.Enable='on';end
end
