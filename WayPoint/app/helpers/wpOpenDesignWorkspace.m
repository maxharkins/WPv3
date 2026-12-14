function win=wpOpenDesignWorkspace(app,closeAppWithWindow,initialDirty)
% Nonmodal spatial editor with explicit reference-image acquisition actions.
% wpOpenDesignWorkspace([]) opens a hardware-free editor for testing.
    if nargin<1,app=[];end
    if nargin<2,closeAppWithWindow=false;end
    if nargin<3,initialDirty=false;end
    hosted = ~isempty(app);
    connected = hosted && ~(isobject(app) && isprop(app,'Debug') && app.Debug);
    if hosted && isobject(app) && isprop(app,'hDesign')
        design = app.hDesign;
    else
        scene = [];
        if hosted, scene = getappdata(app.UIFigure,'WPDesignScene'); end
        if isempty(scene), scene = WPDesignScene; end
        design = WPDesignController(scene);
    end
    if isgraphics(design.hWindow)
        win = design.hWindow; figure(win); return;
    end
    wpMosaicHardwareTrace('start_design_session',struct('connected',connected));
    scene = design.hScene;
    scene.ensureCircleStyles();
    win=uifigure('Name','WayPoint | Design','Position',[100 100 1250 820],'Tag','WPDesignWorkspace');
    if ~connected, win.Name = 'WayPoint | Design (Offline)'; end
    design.hWindow = win;
    inspector = [];
    if hosted
        % The legacy readers used by capture tools still see the same handles.
        setappdata(win,'WPApp',app);
        setappdata(app.UIFigure,'WPDesignWorkspace',win);
        setappdata(app.UIFigure,'WPDesignScene',scene);
        parentListener=addlistener(app.UIFigure,'ObjectBeingDestroyed',@(~,~)delete(win));
        setappdata(win,'ParentListener',parentListener);
    end
    selected=0;mode='Select';pending=[];drag=[];undoStack={};redoStack={};dirty=logical(initialDirty);show3D=false;
    lastRevision=scene.Revision;rendering=false;
    mosaicSelected=false;mosaicRegion=[];stageXY=[NaN NaN];stageTimer=[];stageMarker=[];stageOutline=[];
    mosaicValues=[scene.ViewZ scene.ViewZ 1.3 15 0 5]; % Z min/max, zoom, overlap µm, power %, Z step
    stageMarkerFOV=[NaN NaN]; % Refreshed by render, never by the polling timer.
    objectSelection=[];
    stackEnabled=false;
    if connected
        stageClient=wpGetStageClient(app);
        if stageClient.isFresh(),stageXY=stageClient.Latest.reported_xy_um(:).';end
        mosaicValues(1:2)=wpGetTrackedZ(app);
        mosaicValues(5)=double(app.hSI.hBeams.powers(1));
        savedMosaic=getappdata(app.UIFigure,'WPDesignMosaicSettings');
        if isstruct(savedMosaic)&&all(isfield(savedMosaic,{'Region','Values'}))
            mosaicRegion=savedMosaic.Region;[mosaicValues,stackEnabled]=readMosaicValues(savedMosaic);
            mosaicSelected=~isempty(mosaicRegion);
        end
    end
    stageFramed=all(isfinite(stageXY));
    bg=[.15 .15 .15];fg=[.92 .92 .92];accent=[.25 .8 .8];
    win.Color=bg;
    root=uigridlayout(win,[2 3]);root.RowHeight={'1x',213};root.ColumnWidth={160,'1x',240};
    root.BackgroundColor=bg;
    left=uigridlayout(root,[14 1]);left.Layout.Row=[1 2];left.Layout.Column=1;
    left.RowHeight={28,56,20,42,'1x',18,60,28,32,28,24,86,39,25};left.BackgroundColor=bg;
    left.RowSpacing=6;
    drawMosaic=uibutton(left,'Text','Draw mosaic','Tag','DesignDrawMosaic', ...
        'ButtonPushedFcn',@(~,~)changeTool('Mosaic'));
    drawMosaic.Layout.Row=1;
    drawingTools=uigridlayout(left,[2 2]);drawingTools.Padding=[0 0 0 0];
    drawingTools.RowSpacing=4;drawingTools.ColumnSpacing=4;drawingTools.BackgroundColor=bg;drawingTools.Layout.Row=2;
    for drawingTool=["Channel","Circle","Rectangle","Polygon"]
        name=char(drawingTool);
        uibutton(drawingTools,'Text',name,'Tag',['DesignDraw' name], ...
            'ButtonPushedFcn',@(~,~)changeTool(name));
    end
    objectsHeading=label(left,'Objects');objectsHeading.Layout.Row=3;
    objects = uihtml(left,'HTMLSource',fullfile(fileparts(mfilename('fullpath')),'wpDesignObjectList.html'), ...
        'Tag','DesignObjects','HTMLEventReceivedFcn',@objectListEvent);
    objectClipboard = {};
    objects.Layout.Row=4;objects.Layout.Column=1;
    imagesHeading=label(left,'Images');imagesHeading.Layout.Row=6;imagesHeading.Layout.Column=1;
    visibility=uigridlayout(left,[3 1]);visibility.Padding=0;visibility.RowSpacing=0;
    visibility.RowHeight={18,18,18};visibility.BackgroundColor=bg;visibility.Layout.Row=7;
    images=uicheckbox(visibility,'Text','Show Mosaic','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    guides=uicheckbox(visibility,'Text','Show guides','Value',false,'FontColor',fg,'Tag','DesignMosaicGuides', ...
        'Tooltip','Show tile outlines and the dashed waypoint path.','ValueChangedFcn',@(~,~)render);
    ghosts=uicheckbox(visibility,'Text','Show other depths','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    images.Tooltip='Show or hide reference images and captured mosaic tiles.';
    ghosts.Tooltip='Show faint outlines of objects at other depths in the XY view.';
    fileButtons=uigridlayout(left,[1 2]);fileButtons.Padding=0;fileButtons.ColumnSpacing=6;fileButtons.BackgroundColor=bg;fileButtons.Layout.Row=8;
    uibutton(fileButtons,'Text','Open…','Tooltip','Load a saved WayPoint scene from a MAT file.','ButtonPushedFcn',@(~,~)safe(@loadScene));
    uibutton(fileButtons,'Text','Save…','Tooltip','Save the scene and mosaic settings to a MAT file.','ButtonPushedFcn',@(~,~)safe(@saveScene));
    mosaicButton=uibutton(left,'Text','Grab mosaic','Tag','DesignGrabMosaic', ...
        'Tooltip','Acquire microscope images across the defined mosaic region and Z range.', ...
        'ButtonPushedFcn',@(~,~)safe(@grabMosaic),'Enable',onoff(connected));
    mosaicButton.Layout.Row=9;
    clearImagesButton=uibutton(left,'Text','Clear images','Tag','DesignClearImages', ...
        'Tooltip','Remove captured tiles and reference images from this scene. Undo restores them.', ...
        'ButtonPushedFcn',@(~,~)safe(@clearImages));
    clearImagesButton.Layout.Row=10;
    stageLabel=label(left,'Stage XY unavailable');stageLabel.WordWrap='on';stageLabel.Tag='DesignStagePosition';stageLabel.Layout.Row=11;
    histogramAx=uiaxes(left,'Color',bg,'XColor',fg,'YTick',[],'Tag','DesignHistogram');
    histogramAx.Layout.Row=12;
    disableDefaultInteractivity(histogramAx);histogramAx.Toolbar.Visible='off';
    bounds=uigridlayout(left,[2 2]);bounds.Padding=0;bounds.RowHeight={16,23};bounds.RowSpacing=0;bounds.BackgroundColor=bg;bounds.Layout.Row=13;
    label(bounds,'Black');label(bounds,'White');
    black=uieditfield(bounds,'numeric','Tooltip','Black level in image intensity units', ...
        'Tag','DesignBlackLevel','ValueChangedFcn',@(~,~)editContrast());
    white=uieditfield(bounds,'numeric','Tooltip','White level in image intensity units', ...
        'Tag','DesignWhiteLevel','ValueChangedFcn',@(~,~)editContrast());
    autoContrast=uibutton(left,'Text','Auto (5–95%)','Tag','DesignAutoContrast', ...
        'Tooltip','Use the 5th percentile for black and the 95th percentile for white.', ...
        'ButtonPushedFcn',@(~,~)safe(@applyAutoContrast));
    autoContrast.Layout.Row=14;
    contrast=[];histogramKey={};counts=[];edges=[];blackLine=[];whiteLine=[];
    ax=uiaxes(root,'Color',bg,'XColor',fg,'YColor',fg,'ZColor',fg,'Tag','DesignXY');
    ax.Layout.Row=1;ax.Layout.Column=2;hold(ax,'on');axis(ax,'equal');view(ax,2);
    ax.XLim=[-250 250];ax.YLim=[-250 250];ax.ZDir='reverse';xlabel(ax,'X (µm)');ylabel(ax,'Y (µm)');
    if all(isfinite(stageXY))
        [fx,fy]=wpImagingFOVXY(mosaicValues(3));
        ax.XLim=stageXY(1)+[-1 1]*fx;ax.YLim=stageXY(2)+[-1 1]*fy;
    end
    ax.Toolbar.Visible='on';disableDefaultInteractivity(ax);
    ax.ButtonDownFcn=@canvasDown;
    ablation=wpDesignAblationPanel(root,win,app,design,connected,bg,fg,@checkpoint);
    depth=uigridlayout(root,[2 3]);depth.Layout.Row=2;depth.Layout.Column=2;
    depth.RowHeight={28,'1x'};depth.ColumnWidth={48,90,'1x'};depth.BackgroundColor=bg;
    label(depth,'View Z');
    zedit=uieditfield(depth,'numeric','Value',scene.ViewZ,'ValueChangedFcn',@(src,~)setZ(src.Value),'Tag','DesignZ');
    slider=uislider(depth,'Limits',[-100 100],'Value',max(-100,min(100,scene.ViewZ)), ...
        'ValueChangingFcn',@(~,e)setZ(e.Value),'ValueChangedFcn',@(~,e)setZ(e.Value));
    slider.Tooltip='Browse depths in the scene preview.';
    slider.MajorTicks=[];slider.MinorTicks=[];
    zedit.Tooltip='Enter the Z depth to display in the scene preview (µm).';
    sectionAx=uiaxes(depth,'Color',bg,'XColor',fg,'YColor',fg,'Tag','DesignXZ');sectionAx.Layout.Row=2;sectionAx.Layout.Column=[1 3];
    sectionAx.YDir='reverse';ylabel(sectionAx,'Z (µm)');hold(sectionAx,'on');disableDefaultInteractivity(sectionAx);
    status=stageLabel;status.Tag='DesignStatus';
    win.WindowButtonMotionFcn=@pointerMove;win.WindowButtonUpFcn=@pointerUp;
    win.WindowScrollWheelFcn=@scroll;win.WindowKeyPressFcn=@key;win.CloseRequestFcn=@closeWindow;
    menu=uimenu(win,'Text','File');
    uimenu(menu,'Text','Import…','MenuSelectedFcn',@(~,~)safe(@importObject));
    uimenu(menu,'Text','Open…','MenuSelectedFcn',@(~,~)safe(@loadScene));
    uimenu(menu,'Text','Save…','MenuSelectedFcn',@(~,~)safe(@saveScene));
    uimenu(menu,'Text','Save Scanpath…','Separator','on','Tag','DesignSaveScanpath', ...
        'MenuSelectedFcn',@(~,~)safe(ablation.SaveScanpath));
    uimenu(menu,'Text','Import Scanpath…','Tag','DesignImportScanpath', ...
        'MenuSelectedFcn',@(~,~)safe(ablation.ImportScanpath));
    uimenu(menu,'Text','Move Scanpath…','Tag','DesignMoveScanpath', ...
        'MenuSelectedFcn',@(~,~)safe(ablation.MoveScanpath));
    menu=uimenu(win,'Text','Edit');
    uimenu(menu,'Text','Undo','MenuSelectedFcn',@(~,~)safe(@undo));
    uimenu(menu,'Text','Redo','MenuSelectedFcn',@(~,~)safe(@redo));
    uimenu(menu,'Text','Copy objects','MenuSelectedFcn',@(~,~)safe(@copyObjects));
    uimenu(menu,'Text','Paste objects','MenuSelectedFcn',@(~,~)safe(@pasteObjects));
    uimenu(menu,'Text','Duplicate objects','MenuSelectedFcn',@(~,~)safe(@duplicate));
    uimenu(menu,'Text','Delete objects','MenuSelectedFcn',@(~,~)safe(@removeObject));
    uimenu(menu,'Text','Group selected recipes','MenuSelectedFcn',@(~,~)safe(@groupSelection));
    uimenu(menu,'Text','Ungroup selected recipes','MenuSelectedFcn',@(~,~)safe(@ungroupSelection));
    menu=uimenu(win,'Text','View');
    uimenu(menu,'Text','Fit','MenuSelectedFcn',@(~,~)safe(@fitView));
    menu=uimenu(win,'Text','Tools');
    for toolName=["Select","Channel","Circle","Rectangle","Polygon","Mosaic"]
        uimenu(menu,'Text',char(toolName),'MenuSelectedFcn',@(~,~)changeTool(char(toolName)));
    end
    menu=uimenu(win,'Text','Settings');
    uimenu(menu,'Text','Advanced Settings…','MenuSelectedFcn',@(~,~)ablation.Advanced());
    uimenu(win,'Text','Calibration…','MenuSelectedFcn',@(~,~)safe(@calibrate));
    objectMenu=uicontextmenu(win,'ContextMenuOpeningFcn',@updateObjectMenu);
    duplicateItem=uimenu(objectMenu,'Text','Duplicate','MenuSelectedFcn',@(~,~)safe(@duplicate));
    renameItem=uimenu(objectMenu,'Text','Rename','MenuSelectedFcn',@(~,~)safe(@renameSelection));
    groupItem = uimenu(objectMenu,'Text','Group scan settings','MenuSelectedFcn',@(~,~)safe(@groupSelection));
    ungroupItem = uimenu(objectMenu,'Text','Ungroup scan settings','MenuSelectedFcn',@(~,~)safe(@ungroupSelection));
    debugMenu = uimenu(win,'Text','Debug');
    uimenu(debugMenu,'Text','Inspect scan plan…','MenuSelectedFcn',@(~,~)inspectPlan());
    toolbar = axtoolbar(ax,{'zoomin','zoomout','pan','rotate','restoreview'});
    icon = fullfile(matlabroot,'toolbox','matlab','icons','tool_zoom_in.png');
    axtoolbarbtn(toolbar,'push','Icon',icon,'Tooltip','Debug: Inspect scan plan', ...
        'ButtonPushedFcn',@(~,~)inspectPlan());
    deleteItem=uimenu(objectMenu,'Text','Delete','Separator','on','MenuSelectedFcn',@(~,~)safe(@removeObject));
    objects.ContextMenu=objectMenu;
    ax.ContextMenu=objectMenu;
    if connected,setappdata(app.UIFigure,'WPDesignRefresh',@render);end
    % Testable public handles: no application/hardware callbacks hidden in tests.
    setappdata(win,'DesignController',design);
    setappdata(win,'ImportSTL',@importSTL);
    setappdata(win,'Scene',scene);setappdata(win,'Refresh',@render);setappdata(win,'Select',@selectIndex);
    setappdata(win,'SetMosaicRegion',@setMosaicRegion);
    setappdata(win,'SetMosaicSettings',@setMosaicSettings);
    render();fitView();
    win.DeleteFcn=@(~,~)cleanupWorkspace();
    if connected
        stageTimer=timer('ExecutionMode','fixedSpacing','Period',.5,'BusyMode','drop', ...
            'Name','WP Designer stage marker','TimerFcn',@(~,~)updateStageMarker());
        start(stageTimer);
    end
    wpMosaicHardwareTrace('designer_open_return');

    function l=label(parent,text),l=uilabel(parent,'Text',text,'FontColor',fg);end
    function safe(action)
        details=struct('action',func2str(action));
        wpMosaicHardwareTrace('designer_action_enter',details);
        try
            action();
            wpMosaicHardwareTrace('designer_action_return',details);
        catch ME
            details.report=getReport(ME,'extended','hyperlinks','off');
            wpMosaicHardwareTrace('designer_action_error',details);
            fprintf(2,'%s\n',getReport(ME,'extended','hyperlinks','off'));
            if isgraphics(win)
                if strcmp(ME.identifier,'WPImaging:MoveFailed')
                    lines=splitlines(string(ME.message));
                    status.Text=lines(1);
                    uialert(win,ME.message,'Mosaic stopped');
                else
                    status.Text=ME.message;uialert(win,ME.message,'Design');
                end
            end
        end
    end
    function inspectPlan()
        if isgraphics(inspector), figure(inspector); return; end
        inspector = wpOpenDesignScanInspector(design,selected);
    end
    function groupSelection()
        if ablation.Running() || numel(objectSelection)<2, return; end
        indices = objectSelection(:).';
        if ismember(selected,indices), indices = [selected indices(indices~=selected)]; end
        recipe = scene.scanSettings(indices(1),ablation.DefaultRecipe());
        checkpoint();
        scene.groupScanSettings(indices,recipe);
        render();
    end
    function ungroupSelection()
        if ablation.Running() || isempty(objectSelection), return; end
        checkpoint();
        scene.ungroupScanSettings(objectSelection);
        render();
    end
    function checkpoint()
        undoStack{end+1}=scene.snapshot();if numel(undoStack)>30,undoStack(1)=[];end
        redoStack={};dirty=true;
    end
    function undo()
        if isempty(undoStack),return;end
        redoStack{end+1}=scene.snapshot();scene.restore(undoStack{end});undoStack(end)=[];
        selected=min(selected,numel(scene.Objects));dirty=true;render();
    end
    function redo()
        if isempty(redoStack),return;end
        undoStack{end+1}=scene.snapshot();scene.restore(redoStack{end});redoStack(end)=[];
        selected=min(selected,numel(scene.Objects));dirty=true;render();
    end
    function selectIndex(i),selected=i;objectSelection=i;mosaicSelected=false;render();end
    function objectListEvent(~,event)
        data = event.HTMLEventData;
        switch event.HTMLEventName
            case 'select'
                if data.Revision ~= scene.Revision, return; end
                objectSelection = validIndices(data.Indices);
                selected = 0;
                if ~isempty(objectSelection), selected = objectSelection(1); end
                mosaicSelected = false;
                render();
            case 'reorder'
                if data.Revision ~= scene.Revision || ablation.Running(), return; end
                moved = validIndices(data.Indices);
                target = data.Target;
                n = numel(scene.Objects);
                if isempty(moved) || target < 1 || target > n+1, return; end
                moved = sort(moved);
                order = setdiff(1:n,moved,'stable');
                before = order < target;
                order = [order(before) moved order(~before)];
                if isequal(order,1:n), return; end
                checkpoint();
                scene.Objects = scene.Objects(order);
                objectSelection = find(ismember(order,moved));
                selected = objectSelection(1);
                scene.touch();
                render();
            case 'command'
                runObjectCommand(char(data));
        end
    end

    function indices = validIndices(values)
        if isempty(values), indices = []; return; end
        indices = unique(double(values(:).'),'stable');
        indices = indices(indices >= 1 & indices <= numel(scene.Objects) & indices == fix(indices));
    end

    function runObjectCommand(command)
        switch command
            case 'copy', safe(@copyObjects);
            case 'paste', safe(@pasteObjects);
            case 'duplicate', safe(@duplicate);
            case 'delete', safe(@removeObject);
            case 'undo', safe(@undo);
            case 'redo', safe(@redo);
            case 'group', safe(@groupSelection);
            case 'ungroup', safe(@ungroupSelection);
        end
    end
    function changeTool(newMode)
        mode=newMode;pending=[];show3D=false;disableDefaultInteractivity(ax);view(ax,2);
        mosaicSelected=strcmp(mode,'Mosaic');
        render();
        if strcmp(mode,'Mosaic')
            status.Text='Mosaic · click two opposite corners';render();
        elseif strcmp(mode,'Rectangle')
            status.Text='Click two opposite corners';
        elseif strcmp(mode,'Polygon')
            status.Text='Click vertices · Enter to finish · Esc to cancel';
        elseif strcmp(mode,'Circle')
            status.Text='Click center, then edge';
        elseif strcmp(mode,'Channel')
            status.Text='Click A, then B';
        else
            status.Text='Design';
        end
    end
    function p=point(),v=ax.CurrentPoint;p=v(1,1:2);end
    function canvasDown(~,~),beginPointer(0,'body');end
    function beginPointer(index,part)
        if strcmp(win.SelectionType,'alt')
            if index>0 && ~ismember(index,objectSelection)
                selected=index;objectSelection=index;
                render();
            end
            return;
        end
        if show3D,return;end
        p=point();
        if ~strcmp(mode,'Select')
            pending(end+1,:)=p;
            if strcmp(mode,'Mosaic')&&size(pending,1)==1
                drag=struct('Kind','mosaic','Start',p);
            end
            if strcmp(mode,'Mosaic')&&size(pending,1)==2
                corners=pending;pending=[];safe(@()setMosaicRegion([min(corners,[],1) max(corners,[],1)]));
                mode='Select';
            elseif strcmp(mode,'Channel')&&size(pending,1)==2
                safe(@finishChannel);
            elseif strcmp(mode,'Circle')&&size(pending,1)==2
                safe(@finishCircle);
            elseif strcmp(mode,'Rectangle')&&size(pending,1)==2
                safe(@finishRectangle);
            else
                render();
            end
            return;
        end
        if strcmp(win.SelectionType,'extend')
            drag=struct('Kind','pan','Start',p,'XLim',ax.XLim,'YLim',ax.YLim);return;
        end
        selected=index;
        mosaicSelected=false;
        if index==-1,mosaicSelected=true;selected=0;render();return;end
        if index>0
            checkpoint();drag=struct('Kind',part,'Start',p,'Object',scene.Objects{index});
        end
        render();
    end
    function finishChannel()
        checkpoint();selected=scene.addChannel([pending(1,:) scene.ViewZ],[pending(2,:) scene.ViewZ],30);
        pending=[];mode='Select';render();
    end
    function finishPolygon()
        if size(pending,1)<3,error('WPDesign:Polygon','Choose at least three vertices.');end
        checkpoint();selected=scene.addPolygon(pending,[scene.ViewZ scene.ViewZ+30]);
        scene.setPolygonFill(selected,true);
        pending=[];mode='Select';render();
    end
    function finishCircle()
        diameter=2*norm(pending(2,:)-pending(1,:));
        if diameter<=0,error('WPDesign:Circle','Choose an edge away from the center.');end
        checkpoint();selected=scene.addCircle(pending(1,:),diameter,[scene.ViewZ scene.ViewZ+30]);
        scene.setCircleStyle(selected,true,true,0);
        pending=[];mode='Select';render();
    end
    function finishRectangle()
        corners=pending;
        pending=[];
        lo=min(corners,[],1);hi=max(corners,[],1);
        if any(lo==hi),error('WPDesign:Rectangle','Choose corners with different X and Y coordinates.');end
        xy=[lo;hi(1) lo(2);hi;lo(1) hi(2)];
        checkpoint();
        selected=scene.addPolygon(xy,[scene.ViewZ scene.ViewZ+30],'Rectangle');
        scene.setPolygonFill(selected,true);
        mode='Select';render();
    end
    function pointerMove(~,~)
        if isempty(drag),return;end
        p=point();delta=p-drag.Start;
        if strcmp(drag.Kind,'mosaic')
            pending=[drag.Start;p];render();return;
        end
        if strcmp(drag.Kind,'pan'),ax.XLim=drag.XLim-delta(1);ax.YLim=drag.YLim-delta(2);return;end
        o=drag.Object;
        if strcmp(drag.Kind,'body')
            if strcmp(o.Kind,'polygon'),o.Polygon=translate(o.Polygon,delta);
            else,o.Points(:,1:2)=o.Points(:,1:2)+delta;end
        elseif strcmp(o.Kind,'circle')
            o.Diameter=max(.01,2*norm(p-o.Points(1,1:2)));
        elseif strcmp(o.Kind,'channel')
            n=1+strcmp(drag.Kind,'b');other=3-n;
            if norm(p-o.Points(other,1:2))<1,return;end
            o.Points(n,1:2)=p;
        end
        scene.Objects{selected}=o;scene.touch();render();
    end
    function pointerUp(~,~)
        if ~isempty(drag)&&strcmp(drag.Kind,'mosaic')
            corners=[drag.Start;point()];
            if all(abs(diff(corners,1,1))>1e-6)
                pending=[];drag=[];safe(@()setMosaicRegion([min(corners,[],1) max(corners,[],1)]));
                mode='Select';return;
            end
            pending=drag.Start;
        end
        drag=[];
    end
    function scroll(~,event)
        if show3D,return;end
        hit=hittest(win);if isempty(hit)||~isequal(ancestor(hit,'axes'),ax),return;end
        p=point();factor=1.15^event.VerticalScrollCount;
        ax.XLim=p(1)+(ax.XLim-p(1))*factor;ax.YLim=p(2)+(ax.YLim-p(2))*factor;
    end
    function key(~,event)
        % Do not steal editing keys from inspector fields.
        if isa(win.CurrentObject,'matlab.ui.control.EditField')||isa(win.CurrentObject,'matlab.ui.control.NumericEditField'),return;end
        switch event.Key
            case 'escape',pending=[];drag=[];mode='Select';render();
            case 'return',if strcmp(mode,'Polygon'),safe(@finishPolygon);end
            case {'delete','backspace'},runObjectCommand('delete');
            otherwise
                if ~any(ismember({'control','command'},event.Modifier)), return; end
                switch event.Key
                    case 'c',runObjectCommand('copy');
                    case 'v',runObjectCommand('paste');
                    case 'd',runObjectCommand('duplicate');
                    case 'z'
                        if ismember('shift',event.Modifier),runObjectCommand('redo');
                        else,runObjectCommand('undo');end
                end
        end
    end
    function setZ(value)
        scene.ViewZ=value;zedit.Value=value;updateSlider();render();
    end
    function updateSlider()
        lo=min(slider.Limits(1),scene.ViewZ-1);hi=max(slider.Limits(2),scene.ViewZ+1);
        for oi=1:numel(scene.Objects)
            o=scene.Objects{oi};
            if ismember(o.Kind,{'polygon','circle'}),zs=o.ZRange;
            else
                zs=[min(o.Points(:,3)) max(o.Points(:,3))];
                if strcmp(o.Kind,'channel'),zs=zs+[-1 1]*o.Diameter/2;end
            end
            lo=min(lo,zs(1)-1);hi=max(hi,zs(2)+1);
        end
        for ti=1:numel(scene.Tiles)
            lo=min(lo,scene.Tiles{ti}.XYZ(3)-1);hi=max(hi,scene.Tiles{ti}.XYZ(3)+1);
        end
        slider.Limits=[lo hi];slider.Value=scene.ViewZ;
    end
    function render()
        if ~isgraphics(win)||rendering,return;end
        rendering=true;renderGuard=onCleanup(@finishRender);
        stageMarkerFOV=wpImagingFOV(mosaicValues(3));
        callers=dbstack(1);
        details=struct('mode',mode,'viewZ',scene.ViewZ,'objects',numel(scene.Objects), ...
            'tiles',numel(scene.Tiles),'show3D',show3D);
        details.callers=callers;
        wpMosaicHardwareTrace('designer_render_enter',details);
        if scene.Revision~=lastRevision,dirty=true;lastRevision=scene.Revision;end
        xl=ax.XLim;yl=ax.YLim;cla(ax);cla(sectionAx);hold(ax,'on');hold(sectionAx,'on');
        tileIndices=[];
        if images.Value&&~show3D&&~isempty(scene.Tiles)
            zs=cellfun(@(t)t.XYZ(3),scene.Tiles);nearest=min(abs(zs-scene.ViewZ));
            tileIndices=reshape(find(abs(zs-scene.ViewZ)<=nearest+1e-6),1,[]);
            for ti=tileIndices
                t=scene.Tiles{ti};
                fov=wpDesignTileFOV(t);
                h=image(ax,'XData',t.XYZ(1)+[-1 1]*fov(1)/2,'YData',t.XYZ(2)+[1 -1]*fov(2)/2, ...
                    'CData',t.Data,'CDataMapping','scaled','HitTest','off');h.PickableParts='none';
            end
            colormap(ax,gray(256));
        end
        updateHistogram(tileIndices);
        clearImagesButton.Enable=onoff(~isempty(scene.Tiles));
        for i=1:numel(scene.Objects)
            [v,f]=scene.mesh(i);o=scene.Objects{i};color=accent;if i~=selected,color=[.65 .7 .78];end
            if show3D||ghosts.Value
                h=patch(ax,'Vertices',v,'Faces',f,'FaceColor',color,'FaceAlpha',.10,'EdgeColor','none');
                h.ButtonDownFcn=@(~,~)beginPointer(i,'body');h.ContextMenu=objectMenu;
            end
            if ~show3D
                if strcmp(o.Kind,'circle')&&(o.FillEnabled||(o.StrokeEnabled&&o.StrokeWidth_um>0))&& ...
                        scene.ViewZ>=o.ZRange(1)&&scene.ViewZ<=o.ZRange(2)
                    region=scene.circleRegion(i);
                    h=plot(ax,region,'FaceColor',color,'FaceAlpha',.25,'EdgeColor','none');
                    h.ButtonDownFcn=@(~,~)beginPointer(i,'body');h.ContextMenu=objectMenu;
                end
                seg=scene.section(i,scene.ViewZ);
                if ~isempty(seg)
                    x=[seg(:,1) seg(:,3) nan(size(seg,1),1)].';y=[seg(:,2) seg(:,4) nan(size(seg,1),1)].';
                    h=plot(ax,x(:),y(:),'Color',color,'LineWidth',2);h.ButtonDownFcn=@(~,~)beginPointer(i,'body');h.ContextMenu=objectMenu;
                end
                if i==selected&&strcmp(o.Kind,'channel')
                    h=plot(ax,o.Points(:,1),o.Points(:,2),':','Color',color);h.ButtonDownFcn=@(~,~)beginPointer(i,'body');h.ContextMenu=objectMenu;
                    for ep=1:2
                        part='a';if ep==2,part='b';end
                        h=plot(ax,o.Points(ep,1),o.Points(ep,2),'o','MarkerSize',9,'MarkerFaceColor',bg,'Color',color,'LineWidth',2);
                        h.ButtonDownFcn=@(~,~)beginPointer(i,part);
                    end
                end
                if i==selected&&strcmp(o.Kind,'circle')
                    h=plot(ax,o.Points(1)+o.Diameter/2,o.Points(2),'o','MarkerSize',9,'MarkerFaceColor',bg,'Color',color,'LineWidth',2);
                    h.ButtonDownFcn=@(~,~)beginPointer(i,'radius');
                end
            end
            patch(sectionAx,'Vertices',v(:,[1 3]),'Faces',f,'FaceColor',color,'FaceAlpha',.08,'EdgeColor','none');
        end
        if ~isempty(mosaicRegion)&&~show3D
            r=mosaicRegion;color=[1 .72 .25];
            h=plot(ax,r([1 3 3 1 1]),r([2 2 4 4 2]),'-','Color',color,'LineWidth',2,'Tag','DesignMosaicRegion');
            h.ButtonDownFcn=@(~,~)beginPointer(-1,'mosaic');
            if guides.Value
                plan=currentMosaicPlan();tiles=wpBuildChannelMosaic(plan,plan.Config.ImagingZoom,plan.Config.TileOverlap,false,1);
                plot(ax,tiles.XY(:,1),tiles.XY(:,2),'o--','Color',color,'MarkerSize',5,'HitTest','off','Tag','DesignMosaicWaypoints');
                for ti=1:size(tiles.XY,1)
                    xy=tiles.XY(ti,:);fov=tiles.FOV_um;
                    plot(ax,xy(1)+[-1 1 1 -1 -1]*fov(1)/2,xy(2)+[-1 -1 1 1 -1]*fov(2)/2,':','Color',color,'HitTest','off','Tag','DesignMosaicTileOutline');
                end
                text(ax,r(1),r(4),sprintf('Mosaic · tiles: %d · Z planes: %d',size(tiles.XY,1),numel(tiles.Z{1})), ...
                    'Color',color,'VerticalAlignment','bottom','HitTest','off');
            end
        end
        stageMarker=plot(ax,NaN,NaN,'+','Color',[.35 1 .45],'MarkerSize',14,'LineWidth',2,'HitTest','off','Tag','DesignStageMarker');
        stageOutline=plot(ax,NaN,NaN,'-','Color',[.35 1 .45],'HitTest','off');updateStageMarker();
        if strcmp(mode,'Mosaic')&&size(pending,1)==2
            r=[min(pending,[],1) max(pending,[],1)];
            plot(ax,r([1 3 3 1 1]),r([2 2 4 4 2]),'--','Color',[1 .72 .25],'HitTest','off');
        elseif ~isempty(pending)
            plot(ax,pending(:,1),pending(:,2),'-o','Color',accent,'HitTest','off');
        end
        yline(sectionAx,scene.ViewZ,'--','Color',accent);
        ax.ZLimMode='auto';
        if show3D,view(ax,3);zlabel(ax,'Z (µm)');else,view(ax,2);end
        ax.YDir='normal';ax.XLim=xl;ax.YLim=yl;
        n=numel(scene.Objects);
        % Match the CSS row height and padding in wpDesignObjectList.html.
        visibleRows = min(6,max(1,n));
        left.RowHeight{4} = 28*visibleRows + 6;
        objectSelection = validIndices(objectSelection);
        if ~ismember(selected,objectSelection), objectSelection = validIndices(selected); end
        objects.Data = struct('Names',{cellfun(@(o)o.Name,scene.Objects,'UniformOutput',false)}, ...
            'Selection',objectSelection,'Revision',scene.Revision);
        wpMosaicHardwareTrace('designer_inspector_enter');
        ablation.Select(selected);zedit.Value=scene.ViewZ;updateSlider();
        % Flush graphics without dispatching hover/timer/acquisition callbacks
        % against the workspace while its axes are being rebuilt.
        setappdata(win,'Dirty',dirty);
        wpMosaicHardwareTrace('designer_render_flush_enter');
        drawnow limitrate nocallbacks;
        wpMosaicHardwareTrace('designer_render_return');
    end
    function updateHistogram(tileIndices)
        key={scene.Revision,tileIndices};
        if ~isequal(key,histogramKey)
            histogramKey=key;
            samples=cell(1,numel(tileIndices));
            for j=1:numel(tileIndices)
                tile=scene.Tiles{tileIndices(j)}.Data;
                if ismatrix(tile)&&~isempty(tile)
                    stride=max(1,floor(numel(tile)/4096));
                    values=double(tile(1:stride:end));
                    samples{j}=reshape(values(isfinite(values)),1,[]);
                end
            end
            values=[samples{:}];counts=[];edges=[];
            cla(histogramAx);hold(histogramAx,'on');
            if ~isempty(values)
                [counts,edges]=histcounts(values,256);
                centers=(edges(1:end-1)+edges(2:end))/2;
                stairs(histogramAx,centers,log1p(counts),'Color',accent);
                histogramAx.XLim=[edges(1) edges(end)];
                blackLine=xline(histogramAx,edges(1),'--','Color',[.55 .55 .55]);
                whiteLine=xline(histogramAx,edges(end),'--','Color',[1 1 1]);
            end
        end
        enabled=onoff(~isempty(counts));
        black.Enable=enabled;white.Enable=enabled;autoContrast.Enable=enabled;
        if isempty(counts),return;end
        if isempty(contrast)
            cumulative=cumsum(counts);
            lo=edges(find(cumulative>=.05*cumulative(end),1));
            hi=edges(find(cumulative>=.95*cumulative(end),1)+1);
            ax.CLim=[lo hi];
        else
            ax.CLim=contrast;
        end
        showContrast(ax.CLim);
    end
    function showContrast(limits)
        black.Value=limits(1);white.Value=limits(2);
        blackLine.Value=limits(1);whiteLine.Value=limits(2);
        extent=[min(edges(1),limits(1)) max(edges(end),limits(2))];
        margin=.025*diff(extent);
        histogramAx.XLim=extent+[-margin margin];
    end
    function editContrast()
        limits=[black.Value white.Value];
        if any(~isfinite(limits))||limits(1)>=limits(2)
            showContrast(ax.CLim);status.Text='Black level must be below white level.';return;
        end
        contrast=limits;ax.CLim=contrast;showContrast(contrast);
    end
    function applyAutoContrast()
        if isempty(counts),return;end
        tileIndices=histogramKey{2};
        pixels=cell(1,numel(tileIndices));
        for j=1:numel(tileIndices)
            tile=scene.Tiles{tileIndices(j)}.Data;
            if ismatrix(tile)&&~isempty(tile)
                pixels{j}=reshape(double(tile(isfinite(tile))),1,[]);
            end
        end
        values=[pixels{:}];
        limits=prctile(values,[5 95]);
        if limits(1)==limits(2)
            limits=[min(values) max(values)];
            if limits(1)==limits(2),limits=edges([1 end]);end
        end
        contrast=limits;ax.CLim=contrast;showContrast(contrast);
    end
    function clearImages()
        if isempty(scene.Tiles),return;end
        if connected&&isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)
            error('WPDesign:Busy','Wait for the current WP workflow to finish before clearing images.');
        end
        checkpoint();
        scene.Tiles={};scene.touch();render();
        status.Text='Images cleared';
    end
    function finishRender()
        rendering=false;
    end
    function updateObjectMenu(~,~)
        groupItem.Enable=onoff(~ablation.Running() && numel(objectSelection)>1);
        ungroupItem.Enable=onoff(~ablation.Running() && any(arrayfun(@(k)~isempty(scene.scanGroup(k)),objectSelection)));
        duplicateItem.Enable=onoff(~isempty(objectSelection));
        renameItem.Enable=onoff(isscalar(objectSelection));
        deleteItem.Enable=onoff(~isempty(objectSelection));
    end
    function renameSelection()
        if ~isscalar(objectSelection),return;end
        idx=objectSelection(1);
        answer=inputdlg('Object name','Rename',1,{scene.Objects{idx}.Name});
        if isempty(answer)||isempty(strtrim(answer{1})),return;end
        checkpoint();scene.Objects{idx}.Name=strtrim(answer{1});scene.touch();render();
    end
    function removeObject()
        if isempty(objectSelection)||ablation.Running(),return;end
        checkpoint();scene.Objects(objectSelection)=[];objectSelection=[];selected=0;scene.touch();render();
    end
    function copyObjects()
        if isempty(objectSelection), return; end
        objectClipboard = copiesFromSelection();
    end

    function copies = copiesFromSelection()
        indices = sort(objectSelection);
        copies = scene.Objects(indices);
        for k = 1:numel(copies)
            copies{k}.ScanSettings = scene.scanSettings(indices(k),ablation.DefaultRecipe());
            copies{k}.ScanGroup = '';
        end
    end

    function pasteObjects()
        insertCopies(objectClipboard);
    end

    function duplicate()
        insertCopies(copiesFromSelection());
    end

    function insertCopies(copies)
        if isempty(copies) || ablation.Running(), return; end
        checkpoint();
        objectSelection = numel(scene.Objects)+(1:numel(copies));
        for k = 1:numel(copies)
            copy = copies{k};
            copy.Name = [copy.Name ' copy'];
            scene.Objects{end+1} = copy;
            scene.transform(objectSelection(k),[10 10 0],[1 1 1],0);
        end
        selected = objectSelection(1);
        render();
    end
    function calibrate()
        if connected,handleCalibratePockelCellButton(app);else,handleCalibratePockelCellButton(win);end
        ablation.RefreshPower();
    end
    function fitView()
        points=zeros(0,3);
        for i=1:numel(scene.Objects),v=scene.mesh(i);points=[points;v];end %#ok<AGROW>
        for i=1:numel(scene.Tiles),t=scene.Tiles{i};fov=wpDesignTileFOV(t);points=[points;t.XYZ+[-fov/2 0];t.XYZ+[fov/2 0]];end %#ok<AGROW>
        if ~isempty(mosaicRegion)
            limits=mosaicZLimits(mosaicValues,stackEnabled,scene.ViewZ);
            points=[points;mosaicRegion(1:2) limits(1);mosaicRegion(3:4) limits(2)];
        end
        if isempty(points)&&all(isfinite(stageXY))
            fov=wpImagingFOV(mosaicValues(3));points=[stageXY-fov scene.ViewZ;stageXY+fov scene.ViewZ];
        end
        if isempty(points),return;end
        lo=min(points,[],1);hi=max(points,[],1);pad=max((hi-lo)*.08,10);
        ax.XLim=[lo(1)-pad(1) hi(1)+pad(1)];ax.YLim=[lo(2)-pad(2) hi(2)+pad(2)];
        if show3D,ax.ZLim=[lo(3)-pad(3) hi(3)+pad(3)];else,ax.ZLimMode='auto';end
        slider.Limits=[min(lo(3)-pad(3),scene.ViewZ-1) max(hi(3)+pad(3),scene.ViewZ+1)];slider.Value=scene.ViewZ;
    end
    function importObject()
        [file,folder]=uigetfile({'*.stl;*.svg;*.png;*.tif;*.tiff;*.jpg;*.jpeg','Geometry or image'}, ...
            'Select import file',fullfile(wpDefaultImportDir(), '*.*'));
        if isequal(file,0),return;end
        path=fullfile(folder,file);[~,~,ext]=fileparts(path);
        switch lower(ext)
            case '.stl'
                if ~importSTL(path),return;end
            case '.svg'
                outlines=wpReadDesignSVG(path);
                answer=inputdlg({'Width (µm)','Extrusion (µm)'},'SVG size',1,{'100','30'});if isempty(answer),return;end
                width=str2double(answer{1});thickness=str2double(answer{2});validateattributes(width,{'numeric'},{'finite','positive'});validateattributes(thickness,{'numeric'},{'finite','nonnegative'});
                allxy=vertcat(outlines{:});lo=min(allxy);hi=max(allxy);span=hi(1)-lo(1);if span<=0,error('WPDesign:SVG','SVG must have nonzero width.');end
                checkpoint();
                for j=1:numel(outlines)
                    xy=(outlines{j}-(lo+hi)/2)*width/span;xy(:,2)=-xy(:,2);xy=xy+[mean(ax.XLim) mean(ax.YLim)];
                    selected=scene.addPolygon(xy,[scene.ViewZ scene.ViewZ+thickness],sprintf('%s %d',file,j));
                end
            otherwise
                data=imread(path);answer=inputdlg({'Width (µm)','Center X (µm)','Center Y (µm)','Z (µm)'},'Reference image',1, ...
                    {'100',num2str(mean(ax.XLim)),num2str(mean(ax.YLim)),num2str(scene.ViewZ)});
                if isempty(answer),return;end
                values=cellfun(@str2double,answer);validateattributes(values,{'numeric'},{'finite'});if values(1)<=0,error('WPDesign:Image','Image width must be positive.');end
                checkpoint();scene.addTile(data,values(2:4).',[values(1) values(1)*size(data,1)/size(data,2)],path);
        end
        dirty=true;render();fitView();
    end
    function accepted=importSTL(path)
        accepted=false;if ablation.Running(),return;end
        [~,name,ext]=fileparts(path);
        try
            meshData=applyScaleRotateAndCenter(parseSTLFile(path));
        catch ME
            if strcmp(ME.identifier,'WPImport:Cancelled'),return;end
            rethrow(ME);
        end
        [v,fill,accepted]=wpDesignMeshDialog(meshData.xyz,meshData.faces,[name ext], ...
            [mean(ax.XLim) mean(ax.YLim)],scene.ViewZ,true);
        if ~accepted,return;end
        checkpoint();selected=scene.addMesh(v,meshData.faces,[name ext]);
        scene.setMeshFill(selected,fill);objectSelection=selected;dirty=true;
    end
    function saveScene()
        [file,folder]=uiputfile('*.mat','Save scene','scene.mat');if isequal(file,0),return;end
        designScene=scene.snapshot();designMosaic=mosaicSettings();
        save(fullfile(folder,file),'designScene','designMosaic','-v7.3');dirty=false;status.Text='Saved';
    end
    function loadScene()
        if ablation.Running(),ablation.Cancel();return;end
        if ~discardChanges(),return;end
        [file,folder]=uigetfile('*.mat','Open scene');if isequal(file,0),return;end
        value=load(fullfile(folder,file));if ~isfield(value,'designScene'),error('WPDesign:Scene','No design scene in this file.');end
        mosaicRegion=[];mosaicSelected=false;stackEnabled=false;
        if isfield(value,'designMosaic')
            m=value.designMosaic;[v,enabled]=readMosaicValues(m);
            if ~isempty(m.Region),buildMosaicPlan(m.Region,v,enabled,scene.ViewZ);end
            mosaicRegion=m.Region;mosaicValues=v;stackEnabled=enabled;mosaicSelected=~isempty(m.Region);saveMosaicSettings();
        end
        checkpoint();scene.restore(value.designScene);lastRevision=scene.Revision;selected=0;dirty=false;render();fitView();status.Text='Opened';
    end

    function grabMosaic()
        if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)||~strcmpi(app.hSI.acqState,'idle')
            error('WPDesign:Busy','Wait for the current acquisition or WP workflow to finish.');
        end
        if isempty(mosaicRegion)
            changeTool('Mosaic');return;
        end
        currentZ=wpGetTrackedZ(app);
        si=app.hSI;
        scanZoom=double(si.hRoiManager.scanZoomFactor);
        scanPower=double(si.hBeams.powers(1));
        zs=currentZ;
        if si.hStackManager.enable
            zs=unique(double(si.hStackManager.zs(:).'),'stable');
            if isempty(zs)||any(~isfinite(zs))
                error('WPDesign:ScanImageStack','ScanImage has no valid stack positions.');
            end
        end
        plan=wpBuildDesignMosaicPlan(mosaicRegion,[min(zs) max(zs)], ...
            scanZoom,.05,scanPower,1,false,zs);
        plan.Config.PreserveZ=plan.A(3)==plan.B(3)&&abs(currentZ-plan.A(3))<=.01;
        checkpoint();
        progress=uiprogressdlg(win,'Title','Grabbing mosaic','Message','Preparing acquisition…','Cancelable','on');
        mosaicButton.Enable='off';
        guard=onCleanup(@()finishDesignMosaic(progress,mosaicButton));
        saveRoot=getappdata(app.UIFigure,'WPDesignMosaicSaveRoot');
        if isempty(saveRoot),saveRoot='';end
        manifest=wpRunChannelMosaic(app,plan,'capture',@cancelled,@updateMosaic,false,saveRoot);
        images.Value=true;show3D=false;disableDefaultInteractivity(ax);
        scene.ViewZ=plan.B(3);dirty=true;render();fitView();
        status.Text=sprintf('Captured mosaic · %d tiles · one GRAB',numel(manifest.captures));
        clear guard;
        function tf=cancelled()
            tf=~isgraphics(win)||~isvalid(progress);
            if ~tf,tf=progress.CancelRequested;end
        end
        function updateMosaic(r)
            details=struct('tile',r.tile,'layer',r.layer,'hasCapture',isfield(r,'capture'));
            wpMosaicHardwareTrace('designer_mosaic_progress_enter',details);
            if isfield(r,'capture'),wpDesignAcceptCapture(app,r.capture,'design-mosaic');end
            if isvalid(progress)
                progress.Value=min(1,((r.tile-1)*r.layers+r.layer)/(r.tiles*r.layers));
                progress.Message=sprintf('Tile %d / %d · plane %d / %d',r.tile,r.tiles,r.layer,r.layers);
            end
            wpMosaicHardwareTrace('designer_mosaic_progress_flush_enter',details);
            % The acquisition wait loop services UI events between tile checks.
            drawnow limitrate nocallbacks;
            wpMosaicHardwareTrace('designer_mosaic_progress_return',details);
        end
    end
    function plan=currentMosaicPlan()
        zoom=mosaicValues(3);
        if connected,zoom=double(app.hSI.hRoiManager.scanZoomFactor);end
        plan=wpBuildDesignMosaicPlan(mosaicRegion,[scene.ViewZ scene.ViewZ],zoom,.05,0,1,false);
    end
    function plan=buildMosaicPlan(region,values,enabled,currentZ)
        zstep=5;
        if enabled,zstep=values(6);end
        limits=mosaicZLimits(values,enabled,currentZ);
        plan=wpBuildDesignMosaicPlan(region,limits,values(3),values(4),values(5),zstep,true);
    end
    function limits=mosaicZLimits(values,enabled,currentZ)
        limits=[currentZ currentZ];
        if enabled,limits=sort(values(1:2));end
    end
    function setMosaicRegion(region)
        validateattributes(region,{'numeric'},{'real','finite','vector','numel',4});
        if any(region(3:4)<=region(1:2)),error('WPDesign:MosaicRegion','Draw a region with positive XY extents.');end
        mosaicRegion=region(:).';mosaicSelected=true;selected=0;dirty=true;saveMosaicSettings();render();
    end

    function setMosaicSettings(region,values,enabled)
        if nargin<3,enabled=values(1)~=values(2);end
        buildMosaicPlan(region,values,enabled,scene.ViewZ);
        mosaicValues=values(:).';stackEnabled=enabled;setMosaicRegion(region);
    end
    function saveMosaicSettings()
        settings=mosaicSettings();setappdata(win,'MosaicSettings',settings);
        if connected,setappdata(app.UIFigure,'WPDesignMosaicSettings',settings);end
    end
    function settings=mosaicSettings()
        settings=struct('Region',mosaicRegion,'Values',mosaicValues,'OverlapUnit','um','StackEnabled',stackEnabled);
    end
    function [values,enabled]=readMosaicValues(settings)
        values=settings.Values;
        if ~isfield(settings,'OverlapUnit')
            values(4)=values(4)/100*min(wpImagingFOV(values(3)));
        end
        enabled=values(1)~=values(2);
        if isfield(settings,'StackEnabled'),enabled=settings.StackEnabled;end
    end
    function updateStageMarker()
        if ~isgraphics(win)||~isgraphics(stageMarker)||~isgraphics(stageOutline)||~isgraphics(stageLabel),return;end
        if connected && wpStageDisplayPaused(app),return;end
        fresh=false;
        if connected
            client=wpGetStageClient(app);[fresh,state]=client.isFresh();
            if fresh,stageXY=state.reported_xy_um(:).';end
        end
        if fresh
            stageLabel.Text=sprintf('Stage XY (µm)\n%.1f, %.1f',stageXY);
            fx=stageMarkerFOV(1);fy=stageMarkerFOV(2);
            if ~stageFramed&&isempty(scene.Objects)&&isempty(scene.Tiles)&&isempty(mosaicRegion)
                ax.XLim=stageXY(1)+[-1 1]*fx;ax.YLim=stageXY(2)+[-1 1]*fy;stageFramed=true;
            end
            stageMarker.XData=stageXY(1);stageMarker.YData=stageXY(2);
            stageOutline.XData=stageXY(1)+[-1 1 1 -1 -1]*fx/2;stageOutline.YData=stageXY(2)+[-1 -1 1 1 -1]*fy/2;
        else
            stageLabel.Text='Stage XY unavailable';stageMarker.XData=NaN;stageMarker.YData=NaN;stageOutline.XData=NaN;stageOutline.YData=NaN;
        end
    end
    function cleanupWorkspace()
        if ~isempty(stageTimer)&&isvalid(stageTimer),stop(stageTimer);delete(stageTimer);end
        if isgraphics(inspector), delete(inspector); end
        design.hWindow = [];
        ablation.Dispose();
    end

    function tf=discardChanges()
        tf=true;if ~dirty,return;end
        choice=uiconfirm(win,'Discard unsaved changes?','Scene','Options',{'Discard','Cancel'},'DefaultOption',2,'CancelOption',2);
        tf=strcmp(choice,'Discard');
    end
    function closeWindow(~,~)
        wpMosaicHardwareTrace('designer_close_enter');
        if ablation.Running(),ablation.Cancel();return;end
        if ~discardChanges()
            wpMosaicHardwareTrace('designer_close_cancelled');
            return;
        end
        if connected&&isgraphics(app.UIFigure),setappdata(app.UIFigure,'WPDesignRefresh',[]);end
        if hosted&&isvalid(parentListener),delete(parentListener);end
        delete(win);
        if closeAppWithWindow && hosted && isvalid(app), delete(app); end
        wpMosaicHardwareTrace('designer_close_return');
    end
end
function value=onoff(tf),if tf,value='on';else,value='off';end,end
function finishDesignMosaic(progress,button)
    if isvalid(progress),close(progress);end
    if isgraphics(button),button.Enable='on';end
end
