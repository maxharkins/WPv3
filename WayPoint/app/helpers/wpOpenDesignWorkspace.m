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
    mosaicValues=[scene.ViewZ scene.ViewZ 1.3 10 0 5]; % Z min/max, zoom, overlap %, power %, Z step
    if connected
        stageClient=wpGetStageClient(app);
        if stageClient.isFresh(),stageXY=stageClient.Latest.reported_xy_um(:).';end
        mosaicValues=[wpGetTrackedZ(app) wpGetTrackedZ(app) double(app.hSI.hRoiManager.scanZoomFactor) 10 double(app.hSI.hBeams.powers(1)) 5];
        savedMosaic=getappdata(app.UIFigure,'WPDesignMosaicSettings');
        if isstruct(savedMosaic)&&all(isfield(savedMosaic,{'Region','Values'}))
            mosaicRegion=savedMosaic.Region;mosaicValues=savedMosaic.Values;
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
    uibutton(bar,'Text','Import…','ButtonPushedFcn',@(~,~)safe(@importObject));
    uibutton(bar,'Text','Transform…','ButtonPushedFcn',@(~,~)safe(@transformObject));
    uibutton(bar,'Text','Duplicate','ButtonPushedFcn',@(~,~)safe(@duplicate));
    uibutton(bar,'Text','Undo','ButtonPushedFcn',@(~,~)undo);
    uibutton(bar,'Text','Redo','ButtonPushedFcn',@(~,~)redo);
    uibutton(bar,'Text','Fit','ButtonPushedFcn',@(~,~)fitView);
    viewButton=uibutton(bar,'Text','3D','ButtonPushedFcn',@(~,~)toggle3D);
    label(bar,'');
    uibutton(bar,'Text','Review…','ButtonPushedFcn',@(~,~)safe(@review));
    left=uigridlayout(root,[11 1]);left.Layout.Row=2;left.Layout.Column=1;
    left.RowHeight={22,'1x',28,22,28,28,28,28,28,28,38};left.BackgroundColor=bg;
    label(left,'Objects');objects=uilistbox(left,'Items',{},'ValueChangedFcn',@pickObject,'Tag','DesignObjects');
    uibutton(left,'Text','Delete','ButtonPushedFcn',@(~,~)safe(@removeObject));
    label(left,'Images');images=uicheckbox(left,'Text','Mosaic','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    ghosts=uicheckbox(left,'Text','Other depths','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    uibutton(left,'Text','Save…','ButtonPushedFcn',@(~,~)safe(@saveScene));
    uibutton(left,'Text','Open…','ButtonPushedFcn',@(~,~)safe(@loadScene));
    uibutton(left,'Text','Capture layer','ButtonPushedFcn',@(~,~)safe(@captureLayer),'Enable',onoff(connected));
    mosaicButton=uibutton(left,'Text','Grab mosaic','Tag','DesignGrabMosaic', ...
        'ButtonPushedFcn',@(~,~)safe(@grabMosaic),'Enable',onoff(connected));
    stageLabel=label(left,'Stage XY unavailable');stageLabel.WordWrap='on';stageLabel.Tag='DesignStagePosition';
    ax=uiaxes(root,'Color',bg,'XColor',fg,'YColor',fg,'ZColor',fg,'Tag','DesignXY');
    ax.Layout.Row=2;ax.Layout.Column=2;hold(ax,'on');axis(ax,'equal');view(ax,2);
    ax.XLim=[-250 250];ax.YLim=[-250 250];ax.ZDir='reverse';xlabel(ax,'X (µm)');ylabel(ax,'Y (µm)');
    if all(isfinite(stageXY))
        [fx,fy]=wpImagingFOVXY(mosaicValues(3));
        ax.XLim=stageXY(1)+[-1 1]*fx;ax.YLim=stageXY(2)+[-1 1]*fy;
    end
    ax.Toolbar.Visible='on';disableDefaultInteractivity(ax);
    ax.ButtonDownFcn=@canvasDown;
    right=uigridlayout(root,[15 2]);right.Layout.Column=3;right.Layout.Row=2;
    right.RowHeight={28,28,28,28,28,28,28,28,28,28,28,28,28,'1x',38};right.ColumnWidth={70,'1x'};right.BackgroundColor=bg;
    name=uieditfield(right,'text','Value','','ValueChangedFcn',@(~,~)safe(@rename));name.Layout.Column=[1 2];
    fields=struct();fieldLabels=struct();spec={'ax','A X';'ay','A Y';'az','A Z';'bx','B X';'by','B Y';'bz','B Z';'diameter','Ø';'bottom','Z min';'top','Z max'};
    for k=1:size(spec,1)
        l=label(right,spec{k,2});l.Layout.Row=k+1;l.Layout.Column=1;
        f=uieditfield(right,'numeric','ValueChangedFcn',@(~,~)safe(@editGeometry),'Tag',['DesignField_' spec{k,1}]);f.Layout.Row=k+1;f.Layout.Column=2;
        fields.(spec{k,1})=f;fieldLabels.(spec{k,1})=l;
    end
    circleFill=uicheckbox(right,'Text','Fill','FontColor',fg,'Tag','DesignCircleFill','ValueChangedFcn',@(~,~)safe(@editStyle));
    circleFill.Layout.Row=11;circleFill.Layout.Column=[1 2];
    circleStroke=uicheckbox(right,'Text','Stroke','Value',true,'FontColor',fg,'Tag','DesignCircleStroke','ValueChangedFcn',@(~,~)safe(@editStyle));
    circleStroke.Layout.Row=12;circleStroke.Layout.Column=[1 2];
    strokeLabel=label(right,'Width');strokeLabel.Layout.Row=13;
    strokeWidth=uieditfield(right,'numeric','Limits',[0 Inf],'Tag','DesignCircleStrokeWidth','ValueChangedFcn',@(~,~)safe(@editStyle));
    strokeWidth.Layout.Row=13;strokeWidth.Layout.Column=2;
    strokeWidth.Tooltip='Stroke width in µm, centered on the circle outline. 0 = one beam-width contour.';
    mosaicFields=struct();mosaicLabels=struct();mosaicSpec={'overlap','Overlap %';'power','Power %';'zstep','Z step'};
    for k=1:3
        l=label(right,mosaicSpec{k,2});l.Layout.Row=k+10;l.Layout.Column=1;
        f=uieditfield(right,'numeric','Tag',['DesignMosaic_' mosaicSpec{k,1}], ...
            'ValueChangedFcn',@(~,~)safe(@editMosaic));f.Layout.Row=k+10;f.Layout.Column=2;
        mosaicFields.(mosaicSpec{k,1})=f;mosaicLabels.(mosaicSpec{k,1})=l;
    end
    hint=label(right,'µm');hint.Layout.Row=15;hint.Layout.Column=[1 2];hint.WordWrap='on';
    depth=uigridlayout(root,[2 3]);depth.Layout.Row=3;depth.Layout.Column=[1 3];depth.RowHeight={28,'1x'};depth.ColumnWidth={18,90,'1x'};depth.BackgroundColor=bg;
    label(depth,'Z');
    zedit=uieditfield(depth,'numeric','Value',scene.ViewZ,'ValueChangedFcn',@(src,~)setZ(src.Value),'Tag','DesignZ');
    slider=uislider(depth,'Limits',[-100 100],'Value',max(-100,min(100,scene.ViewZ)), ...
        'ValueChangingFcn',@(~,e)setZ(e.Value),'ValueChangedFcn',@(~,e)setZ(e.Value));
    slider.Tooltip='View Z only; does not move the microscope.';
    slider.MajorTicks=[];slider.MinorTicks=[];
    zedit.Tooltip='View Z (µm)';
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

    function l=label(parent,text),l=uilabel(parent,'Text',text,'FontColor',fg);end
    function safe(action)
        try
            action();
        catch ME
            fprintf(2,'%s\n',getReport(ME,'extended','hyperlinks','off'));
            if isgraphics(win),status.Text=ME.message;uialert(win,ME.message,'Design');end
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
        wpMosaicHardwareTrace('designer_render_enter');
        if scene.Revision~=lastRevision,dirty=true;lastRevision=scene.Revision;end
        xl=ax.XLim;yl=ax.YLim;cla(ax);cla(sectionAx);hold(ax,'on');hold(sectionAx,'on');
        if images.Value&&~isempty(scene.Tiles)
            zs=cellfun(@(t)t.XYZ(3),scene.Tiles);nearest=min(abs(zs-scene.ViewZ));
            for ti=1:numel(scene.Tiles)
                t=scene.Tiles{ti};if abs(t.XYZ(3)-scene.ViewZ)>nearest+1e-6,continue;end
                if show3D,continue;end
                fov=wpDesignTileFOV(t);
                h=image(ax,'XData',t.XYZ(1)+[-1 1]*fov(1)/2,'YData',t.XYZ(2)+[1 -1]*fov(2)/2, ...
                    'CData',t.Data,'CDataMapping','scaled','HitTest','off');h.PickableParts='none';
            end
            colormap(ax,gray(256));
        end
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
            plan=currentMosaicPlan();tiles=wpBuildChannelMosaic(plan,mosaicValues(3),mosaicValues(4)/100,false,mosaicValues(6));
            r=mosaicRegion;color=[1 .72 .25];
            h=plot(ax,r([1 3 3 1 1]),r([2 2 4 4 2]),'-','Color',color,'LineWidth',2,'Tag','DesignMosaicRegion');
            h.ButtonDownFcn=@(~,~)beginPointer(-1,'mosaic');
            plot(ax,tiles.XY(:,1),tiles.XY(:,2),'o--','Color',color,'MarkerSize',5,'HitTest','off','Tag','DesignMosaicWaypoints');
            for ti=1:size(tiles.XY,1)
                xy=tiles.XY(ti,:);fov=tiles.FOV_um;
                plot(ax,xy(1)+[-1 1 1 -1 -1]*fov(1)/2,xy(2)+[-1 -1 1 1 -1]*fov(2)/2,':','Color',color,'HitTest','off');
            end
            text(ax,r(1),r(4),sprintf('Mosaic · tiles: %d · Z planes: %d',size(tiles.XY,1),numel(tiles.Z{1})), ...
                'Color',color,'VerticalAlignment','bottom','HitTest','off');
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
        syncInspector();zedit.Value=scene.ViewZ;updateSlider();
        % Flush graphics without dispatching hover/timer/acquisition callbacks
        % against the workspace while its axes are being rebuilt.
        setappdata(win,'Dirty',dirty);drawnow limitrate nocallbacks;
        wpMosaicHardwareTrace('designer_render_return');
    end
    function finishRender()
        rendering=false;
    end
    function syncInspector()
        ids=fieldnames(fields);
        rows=repmat({0},1,15);rows{1}=28;rows{14}='1x';rows{15}=38;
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
            keys={'ax','ay','bx','by','bottom','top','diameter'};
            labels={'X min','Y min','X max','Y max','Z min','Z max','Zoom'};
            r=mosaicRegion;if isempty(r),r=[ax.XLim(1) ax.YLim(1) ax.XLim(2) ax.YLim(2)];end
            values=[r mosaicValues(1:3)];
            for j=1:numel(keys)
                f=fields.(keys{j});f.Value=values(j);f.Visible='on';rows{f.Layout.Row}=28;
                fieldLabels.(keys{j}).Text=labels{j};fieldLabels.(keys{j}).Visible='on';
            end
            for mi=1:3
                f=mosaicFields.(mosaicSpec{mi,1});f.Value=mosaicValues(mi+3);f.Visible='on';
                mosaicLabels.(mosaicSpec{mi,1}).Visible='on';rows{mi+10}=28;
            end
            right.RowHeight=rows;hint.Text='Draw two corners · equal Z = one plane';return;
        end
        hint.Text='µm';
        for j=1:size(spec,1),fieldLabels.(spec{j,1}).Text=spec{j,2};end
        if selected<1||selected>numel(scene.Objects),return;end
        o=scene.Objects{selected};name.Enable='on';name.Value=o.Name;
        fieldLabels.ax.Text='A X';fieldLabels.ay.Text='A Y';
        if strcmp(o.Kind,'channel')
            values=[o.Points(1,:) o.Points(2,:) o.Diameter];keys={'ax','ay','az','bx','by','bz','diameter'};
        elseif strcmp(o.Kind,'circle')
            fieldLabels.ax.Text='X';fieldLabels.ay.Text='Y';
            values=[o.Points(1:2) o.Diameter o.ZRange];keys={'ax','ay','diameter','bottom','top'};
            circleFill.Visible='on';circleStroke.Visible='on';strokeWidth.Visible='on';strokeLabel.Visible='on';
            circleFill.Value=o.FillEnabled;circleStroke.Value=o.StrokeEnabled;strokeWidth.Value=o.StrokeWidth_um;
            strokeWidth.Enable=onoff(o.StrokeEnabled);rows(11:13)={28,28,28};
        else
            [v,~]=scene.mesh(selected);values=[min(v(:,3)) max(v(:,3))];keys={'bottom','top'};
        end
        for j=1:numel(keys)
            fields.(keys{j}).Value=values(j);fields.(keys{j}).Visible='on';fieldLabels.(keys{j}).Visible='on';
            rows{fields.(keys{j}).Layout.Row}=28;
        end
        right.RowHeight=rows;
    end
    function rename(),if selected<1,return;end;checkpoint();scene.Objects{selected}.Name=name.Value;scene.touch();render();end
    function editStyle()
        if selected<1,return;end
        checkpoint();scene.setCircleStyle(selected,circleFill.Value,circleStroke.Value,strokeWidth.Value);render();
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
        if ~isempty(mosaicRegion),points=[points;mosaicRegion(1:2) mosaicValues(1);mosaicRegion(3:4) mosaicValues(2)];end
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
        designScene=scene.snapshot();designMosaic=struct('Region',mosaicRegion,'Values',mosaicValues);
        save(fullfile(folder,file),'designScene','designMosaic','-v7.3');dirty=false;status.Text='Saved';
    end
    function loadScene()
        if ~discardChanges(),return;end
        [file,folder]=uigetfile('*.mat','Open scene');if isequal(file,0),return;end
        value=load(fullfile(folder,file));if ~isfield(value,'designScene'),error('WPDesign:Scene','No design scene in this file.');end
        mosaicRegion=[];mosaicSelected=false;
        if isfield(value,'designMosaic')&&~isempty(value.designMosaic.Region)
            m=value.designMosaic;wpBuildDesignMosaicPlan(m.Region,m.Values(1:2),m.Values(3),m.Values(4)/100,m.Values(5),m.Values(6));
            mosaicRegion=m.Region;mosaicValues=m.Values;saveMosaicSettings();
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
        plan=currentMosaicPlan();
        plan.Config.PreserveZ=diff(mosaicValues(1:2))==0&&abs(wpGetTrackedZ(app)-mosaicValues(1))<=.01;
        checkpoint();
        progress=uiprogressdlg(win,'Title','Grabbing mosaic','Message','Preparing acquisition…','Cancelable','on');
        mosaicButton.Enable='off';
        guard=onCleanup(@()finishDesignMosaic(progress,mosaicButton));
        saveRoot=getappdata(app.UIFigure,'WPDesignMosaicSaveRoot');
        if isempty(saveRoot),saveRoot='';end
        manifest=wpRunChannelMosaic(app,plan,'capture',@cancelled,@updateMosaic,false,saveRoot);
        images.Value=true;show3D=false;viewButton.Text='3D';disableDefaultInteractivity(ax);
        scene.ViewZ=mosaicValues(2);dirty=true;render();fitView();
        status.Text=sprintf('Captured mosaic · %d tiles · one GRAB',numel(manifest.captures));
        clear guard;
        function tf=cancelled()
            tf=~isgraphics(win)||~isvalid(progress);
            if ~tf,tf=progress.CancelRequested;end
        end
        function updateMosaic(r)
            if isfield(r,'capture'),wpDesignAcceptCapture(app,r.capture,'design-mosaic');end
            if isvalid(progress)
                progress.Value=min(1,((r.tile-1)*r.layers+r.layer)/(r.tiles*r.layers));
                progress.Message=sprintf('Tile %d / %d · plane %d / %d',r.tile,r.tiles,r.layer,r.layers);
            end
            drawnow;
        end
    end
    function plan=currentMosaicPlan()
        plan=wpBuildDesignMosaicPlan(mosaicRegion,mosaicValues(1:2),mosaicValues(3),mosaicValues(4)/100,mosaicValues(5),mosaicValues(6));
    end
    function setMosaicRegion(region)
        wpBuildDesignMosaicPlan(region,mosaicValues(1:2),mosaicValues(3),mosaicValues(4)/100,mosaicValues(5),mosaicValues(6));
        mosaicRegion=region(:).';mosaicSelected=true;selected=0;dirty=true;saveMosaicSettings();render();
    end
    function editMosaic()
        r=[fields.ax.Value fields.ay.Value fields.bx.Value fields.by.Value];
        v=[fields.bottom.Value fields.top.Value fields.diameter.Value mosaicFields.overlap.Value mosaicFields.power.Value mosaicFields.zstep.Value];
        try
            wpBuildDesignMosaicPlan(r,v(1:2),v(3),v(4)/100,v(5),v(6));
        catch ME
            render();rethrow(ME);
        end
        mosaicRegion=r;mosaicValues=v;dirty=true;saveMosaicSettings();render();
    end
    function setMosaicSettings(region,values)
        wpBuildDesignMosaicPlan(region,values(1:2),values(3),values(4)/100,values(5),values(6));
        mosaicValues=values(:).';setMosaicRegion(region);
    end
    function saveMosaicSettings()
        settings=struct('Region',mosaicRegion,'Values',mosaicValues);setappdata(win,'MosaicSettings',settings);
        if connected,setappdata(app.UIFigure,'WPDesignMosaicSettings',settings);end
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
        if selected<1,error('WPDesign:Selection','Select an object.');end
        reviewApp=[];if connected,reviewApp=app;end
        wpOpenDesignContourReview(reviewApp,scene,selected);
        status.Text='Contour review opened';
    end
    function tf=discardChanges()
        tf=true;if ~dirty,return;end
        choice=uiconfirm(win,'Discard unsaved changes?','Scene','Options',{'Discard','Cancel'},'DefaultOption',2,'CancelOption',2);
        tf=strcmp(choice,'Discard');
    end
    function closeWindow(~,~)
        if ~discardChanges(),return;end
        if connected&&isgraphics(app.UIFigure),setappdata(app.UIFigure,'WPDesignRefresh',[]);end
        if connected&&isvalid(parentListener),delete(parentListener);end
        delete(win);
    end
end
function value=onoff(tf),if tf,value='on';else,value='off';end,end
function finishDesignMosaic(progress,button)
    if isvalid(progress),close(progress);end
    if isgraphics(button),button.Enable='on';end
end
