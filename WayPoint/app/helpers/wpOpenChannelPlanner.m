function wpOpenChannelPlanner(app,designObject)
% Two measured XY marks plus independently editable absolute sample Z depths.
    old=getappdata(app.UIFigure,'WPChannelPlanner');
    if nargin<2,designObject=[];end
    if ~isempty(old)&&isgraphics(old)
        if ~isempty(designObject)
            loadSeed=getappdata(old,'WPDesignLoadChannel');loadSeed(designObject);
        end
        figure(old);return;
    end
    win=uifigure('Name','WayPoint | Two-point channel + before/after mosaics','Position',[150 100 1080 850]);
    setappdata(app.UIFigure,'WPChannelPlanner',win);
    layout=uigridlayout(win,[1 2]); layout.ColumnWidth={330,'1x'};
    panel=uigridlayout(layout,[26 2]);panel.ColumnWidth={'1x',120};panel.RowHeight=repmat({26},1,26);panel.RowSpacing=4;panel.Scrollable='on';
    ax=uiaxes(layout); view(ax,3);gridOn();
    marks={[-11062 -27529],[-10657 -30938]};sessions=cell(1,2);plan=[];cancel=false;imagingRunId='';
    setappdata(win,'WPChannelRunning',false);
    buttons=gobjects(1,2);
    buttons(1)=uibutton(panel,'Text','Set A: current XY','ButtonPushedFcn',@(~,~)mark(1));
    buttons(2)=uibutton(panel,'Text','Set B: current XY','ButtonPushedFcn',@(~,~)mark(2));
    markText=uilabel(panel,'Text','A: [-11062 -27529]  B: [-10657 -30938] (preset)');markText.Layout.Row=2;markText.Layout.Column=[1 2];
    z0=125; % TEMPORARY preset: review with the user before future experiments.
    depthA=field(3,'Start center Z (um)',z0,[-1e6 1e6]);
    depthB=field(4,'End center Z (um)',z0,[-1e6 1e6]);
    depthA.Tooltip='Channel center Z relative to ScanImage sample zero; not raw motor axes Z.';
    depthB.Tooltip=depthA.Tooltip;
    diameter=field(5,'Channel diameter (um)',30,[0.1 1000]);
    zstep=field(6,'Z layer spacing (um)',5,[0.01 100]);
    tileOverlap=field(7,'Tile overlap (%)',10,[0 50]);
    beamOverlap=field(8,'Beam/raster overlap (%)',20,[0 90]);
    waist=field(9,'Beam waist diameter (um)',0.8,[0.01 100]);
    dwell=field(10,'Dwell (ms)',0.75,[0.0001 10000]);
    power=field(11,'Power (%)',100,[0 100]);
    tip=uilabel(panel,'Text','Equal depths = level channel.','FontSize',11);tip.Layout.Row=12;tip.Layout.Column=1;
    pauseButton=uibutton(panel,'Text','Pause','Tag','WPChannelPause', ...
        'ButtonPushedFcn',{@wpToggleChannelPause,app});pauseButton.Layout.Row=12;pauseButton.Layout.Column=2;
    preview=uibutton(panel,'Text','Preview path','ButtonPushedFcn',@(~,~)build());preview.Layout.Row=13;
    clearButton=uibutton(panel,'Text','Clear marks','ButtonPushedFcn',@(~,~)clearMarks());clearButton.Layout.Row=13;clearButton.Layout.Column=2;
    status=uilabel(panel,'Text','Mark A and B, then preview.','WordWrap','on');status.Layout.Row=[14 15];status.Layout.Column=[1 2];
    startButton=uibutton(panel,'Text','START WORKFLOW','BackgroundColor',[0.85 .3 .2],'ButtonPushedFcn',@(~,~)startRun());startButton.Layout.Row=25;
    cancelButton=uibutton(panel,'Text','Cancel','ButtonPushedFcn',@(~,~)requestCancel());cancelButton.Layout.Row=25;cancelButton.Layout.Column=2;
    note=uilabel(panel,'Text','TEMPORARY preset — review A/B, depths and exposure before use.','FontSize',10);note.Layout.Row=26;note.Layout.Column=[1 2];
    softwareBeam=uicheckbox(panel,'Text','Use legacy software beam timing','Value',true, ...
        'ValueChangedFcn',@(~,~)invalidate());softwareBeam.Layout.Row=16;softwareBeam.Layout.Column=[1 2];
    before=uicheckbox(panel,'Text','Image BEFORE','Value',false,'ValueChangedFcn',@(~,~)invalidate());before.Layout.Row=17;before.Layout.Column=1;
    after=uicheckbox(panel,'Text','Image AFTER','Value',false,'ValueChangedFcn',@(~,~)invalidate());after.Layout.Row=17;after.Layout.Column=2;
    imageZoom=field(18,'Mosaic zoom',1.3,[1 100]);
    imagePower=field(19,'Imaging power (%)',40,[0 100]);
    imageZStep=field(20,'Imaging Z spacing (um)',5,[.01 100]);
    fullZ=uicheckbox(panel,'Text','Image full channel Z range','Value',false,'ValueChangedFcn',@(~,~)invalidate());fullZ.Layout.Row=21;fullZ.Layout.Column=[1 2];
    fullZ.Tooltip='One GRAB, one volume per XY. Off: shared endpoint center-depth range. On: include channel radius above/below. All volumes repeat the same Z slices.';
    beforeOnly=uibutton(panel,'Text','Image BEFORE only','ButtonPushedFcn',@(~,~)imageOnly('before'));beforeOnly.Layout.Row=22;
    afterOnly=uibutton(panel,'Text','Image AFTER only','ButtonPushedFcn',@(~,~)imageOnly('after'));afterOnly.Layout.Row=22;afterOnly.Layout.Column=2;
    imageInfo=uilabel(panel,'Text','Imaging uses a separate zoom/power; ablation settings restored.','WordWrap','on','FontSize',11);imageInfo.Layout.Row=[23 24];imageInfo.Layout.Column=[1 2];
    setappdata(win,'WPChannelCancelRequested',false);
    win.CloseRequestFcn=@wpCloseChannelPlanner;
    setappdata(win,'WPDesignLoadChannel',@loadDesignChannel);
    if ~isempty(designObject),loadDesignChannel(designObject);end
    function loadDesignChannel(o)
        if getappdata(win,'WPChannelRunning'),error('WPDesign:Busy','Wait for the current workflow before loading another channel.');end
        if ~strcmp(o.Kind,'channel'),error('WPDesign:Kind','Select a channel.');end
        marks={o.Points(1,1:2),o.Points(2,1:2)};sessions=cell(1,2);
        depthA.Value=o.Points(1,3);depthB.Value=o.Points(2,3);diameter.Value=o.Diameter;
        markText.Text=sprintf('A: %s   B: %s',mat2str(marks{1},6),mat2str(marks{2},6));
        note.Text='Design channel — review geometry and exposure before starting.';
        invalidate();
    end
    function control=field(row,label,value,limits)
        l=uilabel(panel,'Text',label);l.Layout.Row=row;l.Layout.Column=1;
        control=uieditfield(panel,'numeric','Value',value,'Limits',limits,'ValueChangedFcn',@(~,~)invalidate());
        control.Layout.Row=row;control.Layout.Column=2;
    end
    function gridOn(), grid(ax,'on');xlabel(ax,'Stage X (um)');ylabel(ax,'Stage Y (um)');zlabel(ax,'Absolute sample Z (um)');set(ax,'ZDir','reverse'); end
    function invalidate(), plan=[];imagingRunId='';status.Text='Settings changed; preview again.'; end
    function mark(index)
        try
            client=wpGetStageClient(app);client.assertReady();
            marks{index}=client.Latest.reported_xy_um(:).';sessions{index}=client.Latest.session;
            z=wpGetTrackedZ(app);
            if index==1
                depthA.Value=z;
            else
                depthB.Value=z;
            end
            markText.Text=sprintf('A: %s   B: %s',mat2str(marks{1},6),mat2str(marks{2},6));
            invalidate();
        catch ME
            uialert(win,ME.message,'Cannot mark position');
        end
    end
    function clearMarks(),marks=cell(1,2);sessions=cell(1,2);plan=[];cla(ax);markText.Text='A and B are not set.';status.Text='Marks cleared.';end
    function build()
        if isempty(marks{1})||isempty(marks{2}),error('WPChannel:Marks','Set both stage locations first.');end
        zoom=double(app.hSI.hRoiManager.scanZoomFactor);
        [fx,fy]=zoom2microns(zoom);
        cfg=struct('Diameter_um',diameter.Value,'BeamWaist_um',waist.Value, ...
            'ZStep_um',zstep.Value,'FOV_um',min(fx,fy),'Zoom',zoom, ...
            'TileOverlap',tileOverlap.Value/100,'BeamOverlap',beamOverlap.Value/100, ...
            'Dwell_s',dwell.Value/1000,'Power_pct',power.Value,'AllowUnsyncedBeam',softwareBeam.Value, ...
            'ImageBefore',before.Value,'ImageAfter',after.Value,'ImagingZoom',imageZoom.Value, ...
            'ImagingPower_pct',imagePower.Value,'ImagingZStep_um',imageZStep.Value,'ImagingFullZ',fullZ.Value);
        plan=wpBuildChannelPlan([marks{1} depthA.Value],[marks{2} depthB.Value],cfg);
        cla(ax);hold(ax,'on');
        plot3(ax,[plan.A(1) plan.B(1)],[plan.A(2) plan.B(2)],[plan.A(3) plan.B(3)],'k-o','LineWidth',2);
        for t=1:numel(plan.Tiles)
            tile=plan.Tiles(t);h=cfg.FOV_um/2;
            plot3(ax,tile.XY(1)+[-h h h -h -h],tile.XY(2)+[-h -h h h -h],repmat(mean([depthA.Value depthB.Value]),1,5),'Color',[.5 .7 .9]);
            for zi=1:max(1,ceil(numel(tile.Z)/8)):numel(tile.Z)
                seg=tile.Segments{zi}; idx=1:max(1,ceil(size(seg,1)/20)):size(seg,1);
                for j=idx
                    plot3(ax,tile.XY(1)+seg(j,[1 3]),tile.XY(2)+seg(j,[2 4]),[tile.Z(zi) tile.Z(zi)],'Color',[.2 .6 .4]);
                end
            end
        end
        gridOn();axis(ax,'equal');title(ax,'Channel raster preview (decimated)');
        wpPlotChannelWaveforms(plan);
        mosaic=wpBuildChannelMosaic(plan,cfg.ImagingZoom,cfg.TileOverlap,cfg.ImagingFullZ,cfg.ImagingZStep_um);
        phases=double(cfg.ImageBefore)+double(cfg.ImageAfter);
        groups=wpMosaicVolumeGroups(mosaic);grabs=numel(groups)*phases;
        planes=sum(cellfun(@numel,mosaic.Z))*phases;
        grabSeconds=NaN;
        try
            period=double(app.hSI.hRoiManager.scanFramePeriod);
            frames=double(app.hSI.hStackManager.framesPerSlice);
            if isfinite(period)&&isfinite(frames)&&period>0&&frames>0&&grabs>0,grabSeconds=period*frames*planes/grabs;end
        catch
        end
        imageMotion=planes*[.2 .7]+size(mosaic.XY,1)*phases*[.5 1.5];
        plan.Estimate=wpEstimateChannelTime(plan,grabs,grabSeconds,imageMotion);
        e=plan.Estimate;
        status.Text=sprintf('%g um | %d tiles | Ablation ~%s–%s\nWaveforms %s; setup/motion estimated',plan.Length_um,numel(plan.Tiles),wpFormatDuration(e.AblationRange_s(1)),wpFormatDuration(e.AblationRange_s(2)),wpFormatDuration(e.Waveform_s));
        status.Tooltip=sprintf('%d waveform groups. %s',e.WaveformGroups,e.Assumptions);
        if all(isfinite(e.TotalRange_s))
            imageInfo.Text=sprintf('Total ~%s–%s including %d imaging grabs at zoom %g.',wpFormatDuration(e.TotalRange_s(1)),wpFormatDuration(e.TotalRange_s(2)),grabs,cfg.ImagingZoom);
        else
            imageInfo.Text=sprintf('Plus %d imaging grabs at zoom %g; imaging time unknown from current ScanImage settings.',grabs,cfg.ImagingZoom);
        end
    end
    function startRun()
        if getappdata(win,'WPChannelRunning'),return;end
        try
            build();client=wpGetStageClient(app);
            if ~all(cellfun(@(s)isempty(s)||strcmp(s,client.Latest.session),sessions))
                error('WPChannel:Session','Stage session changed. Capture both marks again.');
            end
            setappdata(win,'WPChannelRunning',true);cancel=false;setappdata(win,'WPChannelCancelRequested',false);
            app.isCancelled=false;wpSetChannelPaused(app,false);
            controls=allControls();
            set(controls,'Enable','off');guard=onCleanup(@()restoreChannelControls(win,controls));
            wpRunChannelWorkflow(app,plan,@isCancelled,@progress);
            status.Text='Workflow complete. Images and run metadata saved.';
        catch ME
            fprintf(2,'%s\n',getReport(ME,'extended','hyperlinks','off'));
            status.Text=['Stopped: ' ME.message];uialert(win,ME.message,'Channel ablation');
        end
    end
    function imageOnly(phase)
        if getappdata(win,'WPChannelRunning'),return;end
        try
            build();cancel=false;setappdata(win,'WPChannelRunning',true);setappdata(win,'WPChannelCancelRequested',false);
            app.isCancelled=false;wpSetChannelPaused(app,false);
            controls=allControls();set(controls,'Enable','off');guard=onCleanup(@()restoreChannelControls(win,controls));
            if isempty(imagingRunId),imagingRunId=char(datetime('now','Format','yyyyMMdd-HHmmss-SSS'));end
            plan.Config.RunId=imagingRunId;
            wpRunChannelMosaic(app,plan,phase,@isCancelled,@progress);
            status.Text=[phase ' mosaic complete. Images and XYZ metadata saved.'];
        catch ME
            status.Text=ME.message;uialert(win,ME.message,'Channel mosaic');
        end
    end
    function controls=allControls()
        controls=[buttons depthA depthB diameter zstep tileOverlap beamOverlap waist dwell power preview clearButton startButton softwareBeam before after imageZoom imagePower imageZStep fullZ beforeOnly afterOnly];
    end
    function progress(r)
        if isfield(r,'phase')
            status.Text=sprintf('%s mosaic | tile %d/%d | Z %d/%d',r.phase,r.tile,r.tiles,r.layer,r.layers);
            if isfield(r,'capture')
                try wpUpdateChannelMosaicPreview(app,r.capture,r.phase);catch ME,warning('WPImaging:Preview','Preview: %s',ME.message);end
            end
        else
            status.Text=sprintf('%s | tile %d/%d | layer %d | segments %d/%d',r.status,r.tile,numel(plan.Tiles),r.layer,r.completedSegments,plan.Segments);
        end
    end
    function requestCancel(),cancel=true;setappdata(win,'WPChannelCancelRequested',true);status.Text='Cancelling at next layer boundary...';end
    function tf=isCancelled()
        tf=cancel||~isvalid(app)||~isgraphics(win);
        if ~tf,tf=isequal(getappdata(win,'WPChannelCancelRequested'),true);end
    end
end
function restoreChannelControls(win,controls)
    if ~isgraphics(win),return;end
    setappdata(win,'WPChannelRunning',false);
    set(controls,'Enable','on');
    if isequal(getappdata(win,'WPChannelCloseRequested'),true),delete(win);end
end
