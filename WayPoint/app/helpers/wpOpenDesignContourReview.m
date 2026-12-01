function win=wpOpenDesignContourReview(app,scene,index,runPlan)
% Frozen object geometry with editable exposure recipe, preview, explicit run.
    if nargin<4,runPlan=@wpRunChannelPlan;end
    scene.ensureCircleStyles();
    connected=~isempty(app);frozen=WPDesignScene;frozen.Objects=scene.Objects(index);
    win=uifigure('Name',['Ablation | ' frozen.Objects{1}.Name],'Position',[160 100 1050 760]);
    root=uigridlayout(win,[1 2]);root.ColumnWidth={260,'1x'};
    panel=uigridlayout(root,[13 2]);panel.ColumnWidth={'1x',105};
    panel.RowHeight={28,28,28,28,28,28,28,28,38,38,38,'1x',28};
    ax=uiaxes(root);hold(ax,'on');grid(ax,'on');axis(ax,'equal');view(ax,3);ax.ZDir='reverse';
    xlabel(ax,'X (µm)');ylabel(ax,'Y (µm)');zlabel(ax,'Z (µm)');
    plan=[];cancel=false;setappdata(win,'Running',false);setappdata(win,'CloseRequested',false);
    step=field(1,'Z step (µm)',setting('QuantFactorZ_um',5),[.001 1e6]);
    waist=field(2,'Beam diameter (µm)',setting('BeamWaistDiameter_um',.8),[.001 1000]);
    overlap=field(3,'Beam overlap (%)',20,[0 90]);
    dwell=field(4,'Dwell (ms)',setting('PixelDwellTime_ms',.01),[.0001 10000]);
    power=field(5,'Power (%)',setting('Power_pct',0),[0 100]);
    zoom=2;if connected,zoom=double(app.hSI.hRoiManager.scanZoomFactor);end
    [fx,fy]=zoom2microns(zoom);fov=field(6,'FOV (µm)',min(fx,fy),[10.01 1e6]);
    if connected,fov.Editable='off';end
    timing=uicheckbox(panel,'Text','Legacy software beam timing','Value',false,'ValueChangedFcn',@(~,~)invalidate());
    timing.Layout.Row=7;timing.Layout.Column=[1 2];
    timing.Tooltip='Explicit fallback for separate beam/XY AO devices. Travel is prepositioned with the beam off.';
    style='Contour only · no fill';o=frozen.Objects{1};
    if strcmp(o.Kind,'circle')
        if o.FillEnabled&&o.StrokeEnabled,style='Fill + stroke';
        elseif o.FillEnabled,style='Fill';
        elseif o.StrokeEnabled&&o.StrokeWidth_um>0,style=sprintf('Stroke · %g µm',o.StrokeWidth_um);
        end
    end
    label=uilabel(panel,'Text',style);label.Layout.Row=8;label.Layout.Column=[1 2];
    preview=uibutton(panel,'Text','Preview path','ButtonPushedFcn',@(~,~)previewPlan());preview.Layout.Row=9;preview.Layout.Column=[1 2];
    start=uibutton(panel,'Text','START ABLATION','Tag','DesignStartAblation','Enable','off','ButtonPushedFcn',@(~,~)startRun());start.Layout.Row=10;start.Layout.Column=[1 2];
    pauseButton=uibutton(panel,'Text','Pause','Enable','off','ButtonPushedFcn',@(~,~)togglePause());pauseButton.Layout.Row=11;
    cancelButton=uibutton(panel,'Text','Cancel','Enable','off','ButtonPushedFcn',@(~,~)requestCancel());cancelButton.Layout.Row=11;cancelButton.Layout.Column=2;
    status=uilabel(panel,'Text','Preview the contour, then start.','WordWrap','on');status.Layout.Row=12;status.Layout.Column=[1 2];
    if ~connected,status.Text='Offline · preview available';end
    note=uilabel(panel,'Text','Geometry copied from workspace.','FontSize',11);note.Layout.Row=13;note.Layout.Column=[1 2];
    controls=[step waist overlap dwell power fov timing preview];win.CloseRequestFcn=@closeWindow;
    setappdata(win,'Preview',@previewPlan);setappdata(win,'FrozenScene',frozen);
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
        plan=[];start.Enable='off';status.Text='Settings changed · preview again.';
    end
    function previewPlan()
        try
            if connected
                zoom=double(app.hSI.hRoiManager.scanZoomFactor);
                [fx,fy]=zoom2microns(zoom);fov.Value=min(fx,fy);
            end
            cfg=struct('ZStep_um',step.Value,'BeamWaist_um',waist.Value,'BeamOverlap',overlap.Value/100, ...
                'Dwell_s',dwell.Value/1000,'Power_pct',power.Value,'FOV_um',fov.Value,'Zoom',zoom, ...
                'AllowUnsyncedBeam',timing.Value);
            plan=wpBuildDesignContourPlan(frozen,1,cfg);cla(ax);hold(ax,'on');
            for t=1:numel(plan.Tiles)
                tile=plan.Tiles(t);
                for z=1:numel(tile.Z)
                    s=tile.Segments{z};x=[s(:,1) s(:,3) nan(size(s,1),1)].'+tile.XY(1);
                    y=[s(:,2) s(:,4) nan(size(s,1),1)].'+tile.XY(2);
                    plot3(ax,x(:),y(:),repmat(tile.Z(z),numel(x),1),'Color',[0 .65 .7]);
                end
            end
            axis(ax,'equal');title(ax,'Exposed paths · travel blanked');
            setappdata(win,'Plan',plan);
            status.Text=sprintf('%d tiles · %d continuous scans · %.1f µm contour',numel(plan.Tiles),plan.Strokes,plan.ExposedLength_um);
            if connected,start.Enable='on';end
        catch ME
            invalidate();status.Text=ME.message;uialert(win,ME.message,'Contour preview');
        end
    end
    function startRun()
        if isequal(getappdata(win,'Running'),true)||isempty(plan)||~connected,return;end
        if plan.Config.Power_pct<=0,uialert(win,'Set an ablation power above zero and preview again.','Power');return;end
        setappdata(win,'Running',true);cancel=false;set(controls,'Enable','off');start.Enable='off';pauseButton.Enable='on';cancelButton.Enable='on';
        guard=onCleanup(@()restoreContourReview(win,app,controls,start,pauseButton,cancelButton));
        app.isCancelled=false;wpSetChannelPaused(app,false);
        try
            status.Text='Ablating contours…';
            result=runPlan(app,plan,@cancelled,@progress);setappdata(win,'Result',result);
            status.Text='Ablation complete.';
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
    set(controls,'Enable','on');start.Enable='on';pauseButton.Enable='off';pauseButton.Text='Pause';cancelButton.Enable='off';
end
