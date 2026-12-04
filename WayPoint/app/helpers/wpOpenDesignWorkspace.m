function win=wpOpenDesignWorkspace(app)
% Nonmodal spatial editor with explicit reference-image acquisition actions.
% wpOpenDesignWorkspace([]) opens a hardware-free editor for testing.
    connected=nargin>0&&~isempty(app);
    if connected
        old=getappdata(app.UIFigure,'WPDesignWorkspace');
        if ~isempty(old)&&isgraphics(old),figure(old);win=old;return;end
        scene=getappdata(app.UIFigure,'WPDesignScene');
    else
        scene=[];
    end
    wpMosaicHardwareTrace('start_design_session',struct('connected',connected));
    if isempty(scene),scene=WPDesignScene;end
    scene.ensureCircleStyles();
    win=uifigure('Name','WayPoint | Design','Position',[100 100 1250 820],'Tag','WPDesignWorkspace');
    if connected
        setappdata(app.UIFigure,'WPDesignWorkspace',win);
        setappdata(app.UIFigure,'WPDesignScene',scene);
        parentListener=addlistener(app.UIFigure,'ObjectBeingDestroyed',@(~,~)delete(win));
        setappdata(win,'ParentListener',parentListener);
    end
    selected=0;mode='Select';pending=[];drag=[];undoStack={};redoStack={};dirty=false;show3D=false;
    lastRevision=scene.Revision;rendering=false;
    mosaicSelected=false;mosaicRegion=[];stageXY=[NaN NaN];stageTimer=[];stageMarker=[];stageOutline=[];
    mosaicValues=[scene.ViewZ scene.ViewZ 1.3 15 0 5]; % Z min/max, zoom, overlap µm, power %, Z step
    contourReviews=gobjects(0);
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
    bg=[.12 .15 .19];fg=[.86 .91 .95];accent=[.25 .8 .8];
    win.Color=bg;
    root=uigridlayout(win,[4 3]);root.RowHeight={38,'1x',120,24};root.ColumnWidth={160,'1x',190};
    root.BackgroundColor=bg;
    bar=uigridlayout(root,[1 10]);bar.Layout.Column=[1 3];bar.RowHeight={'1x'};
    bar.ColumnWidth={90,100,90,85,65,65,65,65,'1x',105};bar.Padding=0;bar.BackgroundColor=bg;
    tool=uidropdown(bar,'Items',{'Select','Channel','Circle','Polygon','Mosaic'},'ValueChangedFcn',@changeTool,'Tag','DesignTool');
    tool.Tooltip='Select and drag objects, draw geometry, or define a mosaic region.';
    uibutton(bar,'Text','Import…','Tooltip','Import an STL mesh, SVG outline, or PNG, TIFF, or JPEG reference image.','ButtonPushedFcn',@(~,~)safe(@importObject));
    uibutton(bar,'Text','Transform…','Tooltip','Move the selected object by XYZ offsets, scale each axis, or rotate in the XY plane.','ButtonPushedFcn',@(~,~)safe(@transformObject));
    uibutton(bar,'Text','Duplicate','Tooltip','Copy the selected object with a 10 µm offset along X and Y.','ButtonPushedFcn',@(~,~)safe(@duplicate));
    uibutton(bar,'Text','Undo','Tooltip','Undo the last recorded scene edit.','ButtonPushedFcn',@(~,~)undo);
    uibutton(bar,'Text','Redo','Tooltip','Reapply the last scene edit you undid.','ButtonPushedFcn',@(~,~)redo);
    uibutton(bar,'Text','Fit','Tooltip','Zoom to fit the scene in the view.','ButtonPushedFcn',@(~,~)fitView);
    viewButton=uibutton(bar,'Text','3D','Tooltip','Switch between the XY editing view and the rotatable 3D preview.','ButtonPushedFcn',@(~,~)toggle3D);
    label(bar,'');
    uibutton(bar,'Text','Review…','Tooltip','Review and preview all objects in the scene.','ButtonPushedFcn',@(~,~)safe(@review));
    left=uigridlayout(root,[13 1]);left.Layout.Row=2;left.Layout.Column=1;
    left.RowHeight={22,'1x',28,18,54,28,28,28,25,38,86,39,25};left.BackgroundColor=bg;
    left.RowSpacing=6;
    label(left,'Objects');objects=uilistbox(left,'Items',{},'ValueChangedFcn',@pickObject,'Tag','DesignObjects');
    objects.Tooltip='Select an object to edit its properties.';
    uibutton(left,'Text','Delete','Tooltip','Remove the selected object from the scene.','ButtonPushedFcn',@(~,~)safe(@removeObject));
    label(left,'Images');
    visibility=uigridlayout(left,[3 1]);visibility.Padding=0;visibility.RowSpacing=0;
    visibility.RowHeight={18,18,18};visibility.BackgroundColor=bg;
    images=uicheckbox(visibility,'Text','Show Mosaic','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    guides=uicheckbox(visibility,'Text','Show guides','Value',false,'FontColor',fg,'Tag','DesignMosaicGuides', ...
        'Tooltip','Show tile outlines and the dashed waypoint path.','ValueChangedFcn',@(~,~)render);
    ghosts=uicheckbox(visibility,'Text','Show other depths','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    images.Tooltip='Show or hide reference images and captured mosaic tiles.';
    ghosts.Tooltip='Show faint outlines of objects at other depths in the XY view.';
    fileButtons=uigridlayout(left,[1 2]);fileButtons.Padding=0;fileButtons.ColumnSpacing=6;fileButtons.BackgroundColor=bg;
    uibutton(fileButtons,'Text','Open…','Tooltip','Load a saved WayPoint scene from a MAT file.','ButtonPushedFcn',@(~,~)safe(@loadScene));
    uibutton(fileButtons,'Text','Save…','Tooltip','Save the scene and mosaic settings to a MAT file.','ButtonPushedFcn',@(~,~)safe(@saveScene));
    uibutton(left,'Text','Capture layer','Tooltip','Capture the current microscope field of view as a reference image.','ButtonPushedFcn',@(~,~)safe(@captureLayer),'Enable',onoff(connected));
    mosaicButton=uibutton(left,'Text','Grab mosaic','Tag','DesignGrabMosaic', ...
        'Tooltip','Acquire microscope images across the defined mosaic region and Z range.', ...
        'ButtonPushedFcn',@(~,~)safe(@grabMosaic),'Enable',onoff(connected));
    clearImagesButton=uibutton(left,'Text','Clear images','Tag','DesignClearImages', ...
        'Tooltip','Remove captured tiles and reference images from this scene. Undo restores them.', ...
        'ButtonPushedFcn',@(~,~)safe(@clearImages));
    stageLabel=label(left,'Stage XY unavailable');stageLabel.WordWrap='on';stageLabel.Tag='DesignStagePosition';
    histogramAx=uiaxes(left,'Color',bg,'XColor',fg,'YTick',[],'Tag','DesignHistogram');
    disableDefaultInteractivity(histogramAx);histogramAx.Toolbar.Visible='off';
    bounds=uigridlayout(left,[2 2]);bounds.Padding=0;bounds.RowHeight={16,23};bounds.RowSpacing=0;bounds.BackgroundColor=bg;
    label(bounds,'Black');label(bounds,'White');
    black=uieditfield(bounds,'numeric','Tooltip','Black level in image intensity units', ...
        'Tag','DesignBlackLevel','ValueChangedFcn',@(~,~)editContrast());
    white=uieditfield(bounds,'numeric','Tooltip','White level in image intensity units', ...
        'Tag','DesignWhiteLevel','ValueChangedFcn',@(~,~)editContrast());
    autoContrast=uibutton(left,'Text','Auto (5–95%)','Tag','DesignAutoContrast', ...
        'Tooltip','Use the 5th percentile for black and the 95th percentile for white.', ...
        'ButtonPushedFcn',@(~,~)safe(@applyAutoContrast));
    contrast=[];histogramKey={};counts=[];edges=[];blackLine=[];whiteLine=[];
    ax=uiaxes(root,'Color',bg,'XColor',fg,'YColor',fg,'ZColor',fg,'Tag','DesignXY');
    ax.Layout.Row=2;ax.Layout.Column=2;hold(ax,'on');axis(ax,'equal');view(ax,2);
    ax.XLim=[-250 250];ax.YLim=[-250 250];ax.ZDir='reverse';xlabel(ax,'X (µm)');ylabel(ax,'Y (µm)');
    if all(isfinite(stageXY))
        [fx,fy]=wpImagingFOVXY(mosaicValues(3));
        ax.XLim=stageXY(1)+[-1 1]*fx;ax.YLim=stageXY(2)+[-1 1]*fy;
    end
    ax.Toolbar.Visible='on';disableDefaultInteractivity(ax);
    ax.ButtonDownFcn=@canvasDown;
    right=uigridlayout(root,[19 2]);right.Layout.Column=3;right.Layout.Row=2;
    right.RowHeight=[repmat({28},1,17) {'1x',38}];right.ColumnWidth={100,'1x'};right.BackgroundColor=bg;
    name=uieditfield(right,'text','Value','','ValueChangedFcn',@(~,~)safe(@rename));name.Layout.Column=[1 2];
    name.Tooltip='Edit the selected object name as shown in the Objects list.';
    fields=struct();fieldLabels=struct();spec={'ax','A X';'ay','A Y';'az','A Z';'bx','B X';'by','B Y';'bz','B Z';'diameter','Ø';'bottom','Z min';'top','Z max'};
    for k=1:size(spec,1)
        l=label(right,spec{k,2});l.Layout.Row=k+1;l.Layout.Column=1;
        f=uieditfield(right,'numeric','ValueChangedFcn',@(~,~)safe(@editGeometry),'Tag',['DesignField_' spec{k,1}]);f.Layout.Row=k+1;f.Layout.Column=2;
        fields.(spec{k,1})=f;fieldLabels.(spec{k,1})=l;
    end
    circleFill=uicheckbox(right,'Text','Fill','FontColor',fg,'Tag','DesignCircleFill','ValueChangedFcn',@(~,~)safe(@editStyle));
    circleFill.Layout.Row=11;circleFill.Layout.Column=[1 2];
    circleFill.Tooltip='Rasterize the interior for ablation.';
    circleStroke=uicheckbox(right,'Text','Stroke','Value',true,'FontColor',fg,'Tag','DesignCircleStroke','ValueChangedFcn',@(~,~)safe(@editStyle));
    circleStroke.Layout.Row=12;circleStroke.Layout.Column=[1 2];
    circleStroke.Tooltip='Include the circle outline in the design.';
    strokeLabel=label(right,'Width');strokeLabel.Layout.Row=13;
    strokeWidth=uieditfield(right,'numeric','Limits',[0 Inf],'Tag','DesignCircleStrokeWidth','ValueChangedFcn',@(~,~)safe(@editStyle));
    strokeWidth.Layout.Row=13;strokeWidth.Layout.Column=2;
    strokeWidth.Tooltip='Stroke width in µm, centered on the circle outline. 0 = one beam-width contour.';
    mosaicFields=struct();mosaicLabels=struct();
    mosaicSpec={
        'overlap','Tile overlap (µm)','Minimum overlap between adjacent tiles, shared with ablation review.';
        'power','Power %','Microscope imaging beam power for mosaic acquisition, in percent.';
        'zstep','Step (µm)','Maximum distance between mosaic acquisition planes.'};
    for k=1:3
        l=label(right,mosaicSpec{k,2});l.Layout.Row=k+10;l.Layout.Column=1;
        f=uieditfield(right,'numeric','Tag',['DesignMosaic_' mosaicSpec{k,1}],'Tooltip',mosaicSpec{k,3}, ...
            'ValueChangedFcn',@(~,~)safe(@editMosaic));f.Layout.Row=k+10;f.Layout.Column=2;
        mosaicFields.(mosaicSpec{k,1})=f;mosaicLabels.(mosaicSpec{k,1})=l;
    end
    mosaicFields.zstep.Layout.Row=17;mosaicLabels.zstep.Layout.Row=17;
    stackTitle=label(right,'Stack');stackTitle.Layout.Row=13;stackTitle.Layout.Column=[1 2];
    stackCheck=uicheckbox(right,'Text','Enable stack','Value',stackEnabled,'FontColor',fg, ...
        'Tag','DesignEnableMosaicStack','Tooltip','When off, acquire one plane at the current microscope Z.', ...
        'ValueChangedFcn',@(~,~)safe(@editMosaic));
    stackCheck.Layout.Row=14;stackCheck.Layout.Column=[1 2];
    hint=label(right,'µm');hint.Layout.Row=19;hint.Layout.Column=[1 2];hint.WordWrap='on';
    depth=uigridlayout(root,[2 3]);depth.Layout.Row=3;depth.Layout.Column=[1 3];depth.RowHeight={28,'1x'};depth.ColumnWidth={48,90,'1x'};depth.BackgroundColor=bg;
    label(depth,'View Z');
    zedit=uieditfield(depth,'numeric','Value',scene.ViewZ,'ValueChangedFcn',@(src,~)setZ(src.Value),'Tag','DesignZ');
    slider=uislider(depth,'Limits',[-100 100],'Value',max(-100,min(100,scene.ViewZ)), ...
        'ValueChangingFcn',@(~,e)setZ(e.Value),'ValueChangedFcn',@(~,e)setZ(e.Value));
    slider.Tooltip='Browse depths in the scene preview.';
    slider.MajorTicks=[];slider.MinorTicks=[];
    zedit.Tooltip='Enter the Z depth to display in the scene preview (µm).';
    sectionAx=uiaxes(depth,'Color',bg,'XColor',fg,'YColor',fg,'Tag','DesignXZ');sectionAx.Layout.Row=2;sectionAx.Layout.Column=[1 3];
    sectionAx.YDir='reverse';ylabel(sectionAx,'Z (µm)');hold(sectionAx,'on');disableDefaultInteractivity(sectionAx);
    status=label(root,'Design');status.Tag='DesignStatus';status.Layout.Row=4;status.Layout.Column=[1 3];
    win.WindowButtonMotionFcn=@pointerMove;win.WindowButtonUpFcn=@pointerUp;
    win.WindowScrollWheelFcn=@scroll;win.WindowKeyPressFcn=@key;win.CloseRequestFcn=@closeWindow;
    menu=uimenu(win,'Text','Scene');uimenu(menu,'Text','Save…','MenuSelectedFcn',@(~,~)safe(@saveScene));
    uimenu(menu,'Text','Open…','MenuSelectedFcn',@(~,~)safe(@loadScene));
    if connected,setappdata(app.UIFigure,'WPDesignRefresh',@render);end
    % Testable public handles: no application/hardware callbacks hidden in tests.
    setappdata(win,'Scene',scene);setappdata(win,'Refresh',@render);setappdata(win,'Select',@selectIndex);
    setappdata(win,'SetMosaicRegion',@setMosaicRegion);
    setappdata(win,'SetMosaicSettings',@setMosaicSettings);
    render();fitView();
    if connected
        stageTimer=timer('ExecutionMode','fixedSpacing','Period',.5,'BusyMode','drop', ...
            'Name','WP Designer stage marker','TimerFcn',@(~,~)updateStageMarker());
        start(stageTimer);win.DeleteFcn=@(~,~)deleteStageTimer();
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
    function selectIndex(i),selected=i;mosaicSelected=false;render();end
    function pickObject(~,~)
        mosaicSelected=false;
        if isempty(objects.Value),selected=0;else,selected=str2double(objects.Value);end
        render();
    end
    function changeTool(~,~)
        mode=tool.Value;pending=[];show3D=false;viewButton.Text='3D';disableDefaultInteractivity(ax);view(ax,2);
        mosaicSelected=strcmp(mode,'Mosaic');
        render();
        if strcmp(mode,'Mosaic')
            status.Text='Mosaic · click two opposite corners · edit imaging settings on the right';render();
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
        if show3D,return;end
        p=point();
        if ~strcmp(mode,'Select')
            pending(end+1,:)=p;
            if strcmp(mode,'Mosaic')&&size(pending,1)==1
                drag=struct('Kind','mosaic','Start',p);
            end
            if strcmp(mode,'Mosaic')&&size(pending,1)==2
                corners=pending;pending=[];safe(@()setMosaicRegion([min(corners,[],1) max(corners,[],1)]));
                mode='Select';tool.Value=mode;
            elseif strcmp(mode,'Channel')&&size(pending,1)==2
                safe(@finishChannel);
            elseif strcmp(mode,'Circle')&&size(pending,1)==2
                safe(@finishCircle);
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
        pending=[];mode='Select';tool.Value=mode;render();
    end
    function finishPolygon()
        if size(pending,1)<3,error('WPDesign:Polygon','Choose at least three vertices.');end
        checkpoint();selected=scene.addPolygon(pending,[scene.ViewZ scene.ViewZ+30]);
        pending=[];mode='Select';tool.Value=mode;render();
    end
    function finishCircle()
        diameter=2*norm(pending(2,:)-pending(1,:));
        if diameter<=0,error('WPDesign:Circle','Choose an edge away from the center.');end
        checkpoint();selected=scene.addCircle(pending(1,:),diameter,[scene.ViewZ scene.ViewZ+30]);
        pending=[];mode='Select';tool.Value=mode;render();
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
                mode='Select';tool.Value=mode;return;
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
            case 'escape',pending=[];drag=[];mode='Select';tool.Value=mode;render();
            case 'return',if strcmp(mode,'Polygon'),safe(@finishPolygon);end
            case 'delete',safe(@removeObject);
            case 'z',if ismember('control',event.Modifier),undo();end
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
                h.ButtonDownFcn=@(~,~)beginPointer(i,'body');
            end
            if ~show3D
                if strcmp(o.Kind,'circle')&&(o.FillEnabled||(o.StrokeEnabled&&o.StrokeWidth_um>0))&& ...
                        scene.ViewZ>=o.ZRange(1)&&scene.ViewZ<=o.ZRange(2)
                    region=scene.circleRegion(i);
                    h=plot(ax,region,'FaceColor',color,'FaceAlpha',.25,'EdgeColor','none');
                    h.ButtonDownFcn=@(~,~)beginPointer(i,'body');
                end
                seg=scene.section(i,scene.ViewZ);
                if ~isempty(seg)
                    x=[seg(:,1) seg(:,3) nan(size(seg,1),1)].';y=[seg(:,2) seg(:,4) nan(size(seg,1),1)].';
                    h=plot(ax,x(:),y(:),'Color',color,'LineWidth',2);h.ButtonDownFcn=@(~,~)beginPointer(i,'body');
                end
                if i==selected&&strcmp(o.Kind,'channel')
                    h=plot(ax,o.Points(:,1),o.Points(:,2),':','Color',color);h.ButtonDownFcn=@(~,~)beginPointer(i,'body');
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
                plan=currentMosaicPlan();tiles=wpBuildChannelMosaic(plan,mosaicValues(3),plan.Config.TileOverlap,false,mosaicValues(6));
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
        n=numel(scene.Objects);objects.ItemsData={};objects.Items=cellfun(@(o)o.Name,scene.Objects,'UniformOutput',false);
        objects.ItemsData=arrayfun(@num2str,1:n,'UniformOutput',false);
        if selected>0&&selected<=n,objects.Value=num2str(selected);end
        wpMosaicHardwareTrace('designer_inspector_enter');
        syncInspector();zedit.Value=scene.ViewZ;updateSlider();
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
    function syncInspector()
        ids=fieldnames(fields);
        rows=repmat({0},1,19);rows{1}=28;rows{18}='1x';rows{19}=38;
        stackTitle.Visible='off';stackCheck.Visible='off';
        fields.bottom.Layout.Row=9;fieldLabels.bottom.Layout.Row=9;
        fields.top.Layout.Row=10;fieldLabels.top.Layout.Row=10;
        fields.bottom.Enable='on';fields.top.Enable='on';
        circleFill.Visible='off';circleStroke.Visible='off';strokeWidth.Visible='off';strokeLabel.Visible='off';
        for mi=1:3
            mosaicFields.(mosaicSpec{mi,1}).Visible='off';mosaicLabels.(mosaicSpec{mi,1}).Visible='off';
        end
        for j=1:numel(ids)
            fields.(ids{j}).Visible='off';fieldLabels.(ids{j}).Visible='off';
        end
        right.RowHeight=rows;
        name.Enable='off';name.Value='';
        if mosaicSelected
            name.Value='Mosaic';
            stackTitle.Visible='on';stackCheck.Visible='on';stackCheck.Value=stackEnabled;
            rows(13:14)={22,28};
            fields.bottom.Layout.Row=15;fieldLabels.bottom.Layout.Row=15;
            fields.top.Layout.Row=16;fieldLabels.top.Layout.Row=16;
            fields.bottom.Enable=onoff(stackEnabled);fields.top.Enable=onoff(stackEnabled);
            mosaicFields.zstep.Enable=onoff(stackEnabled);
            keys={'ax','ay','bx','by','bottom','top','diameter'};
            labels={'X min','Y min','X max','Y max','Z limit 1','Z limit 2','Zoom'};
            tips={'Minimum X of the mosaic region (µm).','Minimum Y of the mosaic region (µm).', ...
                'Maximum X of the mosaic region (µm).','Maximum Y of the mosaic region (µm).', ...
                'First stack endpoint (µm), in either order.','Second stack endpoint (µm), in either order.', ...
                'Microscope scan zoom used for mosaic acquisition.'};
            r=mosaicRegion;if isempty(r),r=[ax.XLim(1) ax.YLim(1) ax.XLim(2) ax.YLim(2)];end
            values=[r mosaicValues(1:3)];
            for j=1:numel(keys)
                f=fields.(keys{j});f.Value=values(j);f.Visible='on';rows{f.Layout.Row}=28;
                f.Tooltip=tips{j};
                fieldLabels.(keys{j}).Text=labels{j};fieldLabels.(keys{j}).Visible='on';
            end
            mosaicFields.overlap.Layout.Row=11;mosaicLabels.overlap.Layout.Row=11;
            for mi=1:3
                f=mosaicFields.(mosaicSpec{mi,1});f.Value=mosaicValues(mi+3);f.Visible='on';
                mosaicLabels.(mosaicSpec{mi,1}).Visible='on';rows{f.Layout.Row}=28;
            end
            right.RowHeight=rows;
            if stackEnabled
                hint.Text='Enter the Z limits in either order.';
            else
                hint.Text='Acquire at the current microscope Z.';
            end
            return;
        end
        hint.Text='µm';
        for j=1:size(spec,1),fieldLabels.(spec{j,1}).Text=spec{j,2};end
        if selected<1||selected>numel(scene.Objects),return;end
        o=scene.Objects{selected};name.Enable='on';name.Value=o.Name;
        fieldLabels.ax.Text='A X';fieldLabels.ay.Text='A Y';
        if strcmp(o.Kind,'channel')
            values=[o.Points(1,:) o.Points(2,:) o.Diameter];keys={'ax','ay','az','bx','by','bz','diameter'};
            tips={'Endpoint A X coordinate (µm).','Endpoint A Y coordinate (µm).','Endpoint A depth (µm).', ...
                'Endpoint B X coordinate (µm).','Endpoint B Y coordinate (µm).','Endpoint B depth (µm).', ...
                'Channel diameter (µm).'};
        elseif strcmp(o.Kind,'circle')
            fieldLabels.ax.Text='X';fieldLabels.ay.Text='Y';
            values=[o.Points(1:2) o.Diameter o.ZRange];keys={'ax','ay','diameter','bottom','top'};
            tips={'Circle center X coordinate (µm).','Circle center Y coordinate (µm).','Circle diameter (µm).', ...
                'Minimum circle depth (µm).','Maximum circle depth (µm).'};
            circleFill.Visible='on';circleStroke.Visible='on';strokeWidth.Visible='on';strokeLabel.Visible='on';
            circleFill.Value=o.FillEnabled;circleStroke.Value=o.StrokeEnabled;strokeWidth.Value=o.StrokeWidth_um;
            strokeWidth.Enable=onoff(o.StrokeEnabled);rows(11:13)={28,28,28};
        else
            if strcmp(o.Kind,'polygon')
                circleFill.Visible='on';circleFill.Value=isfield(o,'FillEnabled')&&o.FillEnabled;rows{11}=28;
            end
            [v,~]=scene.mesh(selected);values=[min(v(:,3)) max(v(:,3))];keys={'bottom','top'};
            tips={'Minimum object depth (µm).','Maximum object depth (µm).'};
        end
        for j=1:numel(keys)
            fields.(keys{j}).Value=values(j);fields.(keys{j}).Visible='on';fieldLabels.(keys{j}).Visible='on';
            fields.(keys{j}).Tooltip=tips{j};
            rows{fields.(keys{j}).Layout.Row}=28;
        end
        mosaicFields.overlap.Layout.Row=14;mosaicLabels.overlap.Layout.Row=14;
        mosaicFields.overlap.Value=mosaicValues(4);
        mosaicFields.overlap.Visible='on';mosaicLabels.overlap.Visible='on';rows{14}=28;
        right.RowHeight=rows;
    end
    function rename(),if selected<1,return;end;checkpoint();scene.Objects{selected}.Name=name.Value;scene.touch();render();end
    function editStyle()
        if selected<1,return;end
        checkpoint();
        if strcmp(scene.Objects{selected}.Kind,'polygon')
            scene.setPolygonFill(selected,circleFill.Value);
        else
            scene.setCircleStyle(selected,circleFill.Value,circleStroke.Value,strokeWidth.Value);
        end
        render();
    end
    function editGeometry()
        if mosaicSelected,editMosaic();return;end
        if selected<1,return;end
        o=scene.Objects{selected};
        if strcmp(o.Kind,'circle')
            zr=[fields.bottom.Value fields.top.Value];d=fields.diameter.Value;
            if d<=0||diff(zr)<0,error('WPDesign:Circle','Use a positive diameter and Z max greater than or equal to Z min.');end
            checkpoint();o.Points=[fields.ax.Value fields.ay.Value mean(zr)];o.Diameter=d;o.ZRange=zr;
        elseif strcmp(o.Kind,'channel')
            a=[fields.ax.Value fields.ay.Value fields.az.Value];b=[fields.bx.Value fields.by.Value fields.bz.Value];d=fields.diameter.Value;
            if norm(a(1:2)-b(1:2))<1||d<=0,error('WPDesign:Geometry','Use distinct XY endpoints and a positive diameter.');end
            checkpoint();o.Points=[a;b];o.Diameter=d;
        else
            zr=[fields.bottom.Value fields.top.Value];if diff(zr)<0,error('WPDesign:Depth','Z max must be greater than or equal to Z min.');end
            checkpoint();
            if strcmp(o.Kind,'polygon'),o.ZRange=zr;
            else
                old=[min(o.Points(:,3)) max(o.Points(:,3))];
                if diff(old)<=0,error('WPDesign:Depth','Flat meshes cannot be extruded; import an outline instead.');end
                o.Points(:,3)=zr(1)+(o.Points(:,3)-old(1))*diff(zr)/diff(old);
            end
        end
        scene.Objects{selected}=o;scene.touch();render();
    end
    function removeObject()
        if selected<1,return;end;checkpoint();scene.Objects(selected)=[];selected=min(selected,numel(scene.Objects));scene.touch();render();
    end
    function duplicate()
        if selected<1,return;end;checkpoint();o=scene.Objects{selected};o.Name=[o.Name ' copy'];scene.Objects{end+1}=o;
        selected=numel(scene.Objects);scene.transform(selected,[10 10 0],[1 1 1],0);render();
    end
    function transformObject()
        if selected<1,return;end
        values=inputdlg({'ΔX (µm)','ΔY (µm)','ΔZ (µm)','Scale X','Scale Y','Scale Z','Rotate XY (°)'},'Transform',1,{'0','0','0','1','1','1','0'});
        if isempty(values),return;end
        v=cellfun(@str2double,values);if any(~isfinite(v))||any(v(4:6)<=0),error('WPDesign:Transform','Use finite values and positive scales.');end
        checkpoint();scene.transform(selected,v(1:3).',v(4:6).',v(7));render();
    end
    function toggle3D()
        show3D=~show3D;
        if show3D
            viewButton.Text='XY';ax.Interactions=[rotateInteraction zoomInteraction];
        else
            viewButton.Text='3D';disableDefaultInteractivity(ax);
        end
        render();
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
        [file,folder]=uigetfile({'*.stl;*.svg;*.png;*.tif;*.tiff;*.jpg;*.jpeg','Geometry or image'});
        if isequal(file,0),return;end
        path=fullfile(folder,file);[~,~,ext]=fileparts(path);
        switch lower(ext)
            case '.stl'
                meshData=parseSTLFile(path);
                answer=inputdlg({'Microns per STL unit'},'STL units',1,{'1'});if isempty(answer),return;end
                factor=str2double(answer{1});validateattributes(factor,{'numeric'},{'scalar','finite','positive'});
                v=meshData.xyz*factor;v=v-(min(v,[],1)+max(v,[],1))/2+[mean(ax.XLim) mean(ax.YLim) scene.ViewZ];
                checkpoint();selected=scene.addMesh(v,meshData.faces,file);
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
    function saveScene()
        [file,folder]=uiputfile('*.mat','Save scene','scene.mat');if isequal(file,0),return;end
        designScene=scene.snapshot();designMosaic=mosaicSettings();
        save(fullfile(folder,file),'designScene','designMosaic','-v7.3');dirty=false;status.Text='Saved';
    end
    function loadScene()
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
    function captureLayer()
        if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)
            error('WPDesign:Busy','Wait for the current WP workflow to finish before capturing a layer.');
        end
        if ~strcmpi(app.hSI.acqState,'idle'),error('WPDesign:Busy','ScanImage must be idle.');end
        if app.hSI.hStackManager.enable,error('WPDesign:Stack','Disable stack acquisition to capture a single reference plane.');end
        out=wpCaptureDesignLayer(app);metadata=out.metadata;
        added=wpDesignAcceptCapture(app,out);
        if added==0,error('WPDesign:CaptureEmpty','Acquisition finished, but no image planes were added.');end
        dirty=true;images.Value=true;show3D=false;viewButton.Text='3D';disableDefaultInteractivity(ax);
        scene.ViewZ=metadata.xyz_um(3);render();fitView();
        status.Text=sprintf('Captured · Z %g µm',scene.ViewZ);
    end
    function grabMosaic()
        if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)||~strcmpi(app.hSI.acqState,'idle')
            error('WPDesign:Busy','Wait for the current acquisition or WP workflow to finish.');
        end
        if isempty(mosaicRegion)
            tool.Value='Mosaic';changeTool();return;
        end
        currentZ=wpGetTrackedZ(app);
        plan=buildMosaicPlan(mosaicRegion,mosaicValues,stackEnabled,currentZ);
        plan.Config.PreserveZ=plan.A(3)==plan.B(3)&&abs(currentZ-plan.A(3))<=.01;
        checkpoint();
        progress=uiprogressdlg(win,'Title','Grabbing mosaic','Message','Preparing acquisition…','Cancelable','on');
        mosaicButton.Enable='off';
        guard=onCleanup(@()finishDesignMosaic(progress,mosaicButton));
        saveRoot=getappdata(app.UIFigure,'WPDesignMosaicSaveRoot');
        if isempty(saveRoot),saveRoot='';end
        manifest=wpRunChannelMosaic(app,plan,'capture',@cancelled,@updateMosaic,false,saveRoot);
        images.Value=true;show3D=false;viewButton.Text='3D';disableDefaultInteractivity(ax);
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
        plan=buildMosaicPlan(mosaicRegion,mosaicValues,stackEnabled,scene.ViewZ);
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
        buildMosaicPlan(region,mosaicValues,stackEnabled,scene.ViewZ);
        mosaicRegion=region(:).';mosaicSelected=true;selected=0;dirty=true;saveMosaicSettings();render();
    end
    function editMosaic()
        if ~mosaicSelected
            try
                setTileOverlap(mosaicFields.overlap.Value);
            catch ME
                render();rethrow(ME);
            end
            return;
        end
        r=[fields.ax.Value fields.ay.Value fields.bx.Value fields.by.Value];
        v=[fields.bottom.Value fields.top.Value fields.diameter.Value mosaicFields.overlap.Value mosaicFields.power.Value mosaicFields.zstep.Value];
        try
            if v(4)~=mosaicValues(4),validateTileOverlap(v(4));end
            buildMosaicPlan(r,v,stackCheck.Value,scene.ViewZ);
        catch ME
            render();rethrow(ME);
        end
        mosaicRegion=r;mosaicValues=v;stackEnabled=stackCheck.Value;dirty=true;saveMosaicSettings();render();
    end
    function setMosaicSettings(region,values,enabled)
        if nargin<3,enabled=values(1)~=values(2);end
        buildMosaicPlan(region,values,enabled,scene.ViewZ);
        mosaicValues=values(:).';stackEnabled=enabled;setMosaicRegion(region);
    end
    function saveMosaicSettings()
        settings=mosaicSettings();setappdata(win,'MosaicSettings',settings);
        if connected,setappdata(app.UIFigure,'WPDesignMosaicSettings',settings);end
        contourReviews=contourReviews(isgraphics(contourReviews));
        for reviewWindow=contourReviews
            syncOverlap=getappdata(reviewWindow,'SyncTileOverlap');syncOverlap(mosaicValues(4));
        end
    end
    function setTileOverlap(value)
        if ~isgraphics(win),return;end
        validateTileOverlap(value);
        v=mosaicValues;v(4)=value;
        if ~isempty(mosaicRegion),buildMosaicPlan(mosaicRegion,v,stackEnabled,scene.ViewZ);end
        mosaicValues=v;dirty=true;saveMosaicSettings();render();
    end
    function validateTileOverlap(value)
        validateattributes(value,{'numeric'},{'scalar','real','finite','>=',0,'<',wpAblationFOV()-10});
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
        fresh=false;
        if connected
            client=wpGetStageClient(app);fresh=client.isFresh();
            if fresh,stageXY=client.Latest.reported_xy_um(:).';end
        end
        if fresh
            stageLabel.Text=sprintf('Stage XY (µm)\n%.1f, %.1f',stageXY);
            [fx,fy]=wpImagingFOVXY(mosaicValues(3));
            if ~stageFramed&&isempty(scene.Objects)&&isempty(scene.Tiles)&&isempty(mosaicRegion)
                ax.XLim=stageXY(1)+[-1 1]*fx;ax.YLim=stageXY(2)+[-1 1]*fy;stageFramed=true;
            end
            stageMarker.XData=stageXY(1);stageMarker.YData=stageXY(2);
            stageOutline.XData=stageXY(1)+[-1 1 1 -1 -1]*fx/2;stageOutline.YData=stageXY(2)+[-1 -1 1 1 -1]*fy/2;
        else
            stageLabel.Text='Stage XY unavailable';stageMarker.XData=NaN;stageMarker.YData=NaN;stageOutline.XData=NaN;stageOutline.YData=NaN;
        end
    end
    function deleteStageTimer()
        if ~isempty(stageTimer)&&isvalid(stageTimer),stop(stageTimer);delete(stageTimer);end
    end
    function review()
        if isempty(scene.Objects),error('WPDesign:Selection','Add an object to the scene.');end
        reviewApp=[];if connected,reviewApp=app;end
        contourReviews(end+1)=wpOpenDesignContourReview(reviewApp,scene,1:numel(scene.Objects),[],mosaicValues(4),@setTileOverlap);
        status.Text='Ablation review opened';
    end
    function tf=discardChanges()
        tf=true;if ~dirty,return;end
        choice=uiconfirm(win,'Discard unsaved changes?','Scene','Options',{'Discard','Cancel'},'DefaultOption',2,'CancelOption',2);
        tf=strcmp(choice,'Discard');
    end
    function closeWindow(~,~)
        wpMosaicHardwareTrace('designer_close_enter');
        if ~discardChanges()
            wpMosaicHardwareTrace('designer_close_cancelled');
            return;
        end
        if connected&&isgraphics(app.UIFigure),setappdata(app.UIFigure,'WPDesignRefresh',[]);end
        if connected&&isvalid(parentListener),delete(parentListener);end
        delete(win);
        wpMosaicHardwareTrace('designer_close_return');
    end
end
function value=onoff(tf),if tf,value='on';else,value='off';end,end
function finishDesignMosaic(progress,button)
    if isvalid(progress),close(progress);end
    if isgraphics(button),button.Enable='on';end
end
