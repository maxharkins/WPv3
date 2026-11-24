function win=wpOpenDesignWorkspace(app)
% Nonmodal spatial editor. No stage motion or laser commands in this window.
% wpOpenDesignWorkspace([]) opens a hardware-free editor for testing.
    connected=nargin>0&&~isempty(app);
    if connected
        old=getappdata(app.UIFigure,'WPDesignWorkspace');
        if ~isempty(old)&&isgraphics(old),figure(old);win=old;return;end
        scene=getappdata(app.UIFigure,'WPDesignScene');
    else,scene=[];end
    if isempty(scene),scene=WPDesignScene;end
    win=uifigure('Name','WayPoint | Design','Position',[100 100 1250 820],'Tag','WPDesignWorkspace');
    if connected
        setappdata(app.UIFigure,'WPDesignWorkspace',win);
        setappdata(app.UIFigure,'WPDesignScene',scene);
        parentListener=addlistener(app.UIFigure,'ObjectBeingDestroyed',@(~,~)delete(win));
        setappdata(win,'ParentListener',parentListener);
    end
    selected=0;mode='Select';pending=[];drag=[];undoStack={};redoStack={};dirty=false;show3D=false;pathLines=[];
    bg=[.12 .15 .19];fg=[.86 .91 .95];accent=[.25 .8 .8];
    win.Color=bg;
    root=uigridlayout(win,[4 3]);root.RowHeight={38,'1x',120,24};root.ColumnWidth={160,'1x',190};
    root.BackgroundColor=bg;
    bar=uigridlayout(root,[1 9]);bar.Layout.Column=[1 3];bar.RowHeight={'1x'};
    bar.ColumnWidth={90,100,90,85,65,65,65,'1x',105};bar.Padding=0;bar.BackgroundColor=bg;
    tool=uidropdown(bar,'Items',{'Select','Channel','Polygon'},'ValueChangedFcn',@changeTool,'Tag','DesignTool');
    uibutton(bar,'Text','Import…','ButtonPushedFcn',@(~,~)safe(@importObject));
    uibutton(bar,'Text','Transform…','ButtonPushedFcn',@(~,~)safe(@transformObject));
    uibutton(bar,'Text','Duplicate','ButtonPushedFcn',@(~,~)safe(@duplicate));
    uibutton(bar,'Text','Undo','ButtonPushedFcn',@(~,~)undo);
    uibutton(bar,'Text','Redo','ButtonPushedFcn',@(~,~)redo);
    uibutton(bar,'Text','Fit','ButtonPushedFcn',@(~,~)fitView);
    viewButton=uibutton(bar,'Text','3D','ButtonPushedFcn',@(~,~)toggle3D);
    uibutton(bar,'Text','Review…','ButtonPushedFcn',@(~,~)safe(@review));
    left=uigridlayout(root,[9 1]);left.RowHeight={22,'1x',28,22,28,28,28,28,28};left.BackgroundColor=bg;
    label(left,'Objects');objects=uilistbox(left,'Items',{},'ValueChangedFcn',@pickObject,'Tag','DesignObjects');
    uibutton(left,'Text','Delete','ButtonPushedFcn',@(~,~)safe(@removeObject));
    label(left,'Images');images=uicheckbox(left,'Text','Mosaic','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    ghosts=uicheckbox(left,'Text','Other depths','Value',true,'FontColor',fg,'ValueChangedFcn',@(~,~)render);
    uibutton(left,'Text','Save…','ButtonPushedFcn',@(~,~)safe(@saveScene));
    uibutton(left,'Text','Open…','ButtonPushedFcn',@(~,~)safe(@loadScene));
    uibutton(left,'Text','Capture layer','ButtonPushedFcn',@(~,~)safe(@captureLayer),'Enable',onoff(connected));
    ax=uiaxes(root,'Color',bg,'XColor',fg,'YColor',fg,'ZColor',fg,'Tag','DesignXY');
    ax.Layout.Row=2;ax.Layout.Column=2;hold(ax,'on');axis(ax,'equal');view(ax,2);
    ax.XLim=[-250 250];ax.YLim=[-250 250];ax.ZDir='reverse';xlabel(ax,'X (µm)');ylabel(ax,'Y (µm)');
    ax.Toolbar.Visible='on';disableDefaultInteractivity(ax);
    ax.ButtonDownFcn=@canvasDown;
    right=uigridlayout(root,[12 2]);right.Layout.Column=3;right.Layout.Row=2;
    right.RowHeight={28,28,28,28,28,28,28,28,28,28,'1x',28};right.ColumnWidth={55,'1x'};right.BackgroundColor=bg;
    name=uieditfield(right,'text','Value','','ValueChangedFcn',@(~,~)safe(@rename));name.Layout.Column=[1 2];
    fields=struct();spec={'ax','A X';'ay','A Y';'az','A Z';'bx','B X';'by','B Y';'bz','B Z';'diameter','Ø';'bottom','Z min';'top','Z max'};
    for k=1:size(spec,1)
        l=label(right,spec{k,2});l.Layout.Row=k+1;l.Layout.Column=1;
        f=uieditfield(right,'numeric','ValueChangedFcn',@(~,~)safe(@editGeometry));f.Layout.Row=k+1;f.Layout.Column=2;
        fields.(spec{k,1})=f;
    end
    hint=label(right,'µm');hint.Layout.Row=12;hint.Layout.Column=[1 2];
    depth=uigridlayout(root,[2 2]);depth.Layout.Row=3;depth.Layout.Column=[1 3];depth.RowHeight={28,'1x'};depth.ColumnWidth={110,'1x'};depth.BackgroundColor=bg;
    zedit=uieditfield(depth,'numeric','Value',scene.ViewZ,'ValueChangedFcn',@(~,~)setZ(zedit.Value),'Tag','DesignZ');
    slider=uislider(depth,'Limits',[-100 100],'Value',max(-100,min(100,scene.ViewZ)), ...
        'ValueChangingFcn',@(~,e)setZ(e.Value),'ValueChangedFcn',@(~,e)setZ(e.Value));
    slider.Tooltip='View Z only; does not move the microscope.';
    sectionAx=uiaxes(depth,'Color',bg,'XColor',fg,'YColor',fg,'Tag','DesignXZ');sectionAx.Layout.Row=2;sectionAx.Layout.Column=[1 2];
    sectionAx.YDir='reverse';ylabel(sectionAx,'Z (µm)');hold(sectionAx,'on');disableDefaultInteractivity(sectionAx);
    status=label(root,'Design');status.Layout.Row=4;status.Layout.Column=[1 3];
    win.WindowButtonMotionFcn=@pointerMove;win.WindowButtonUpFcn=@pointerUp;
    win.WindowScrollWheelFcn=@scroll;win.WindowKeyPressFcn=@key;win.CloseRequestFcn=@closeWindow;
    menu=uimenu(win,'Text','Scene');uimenu(menu,'Text','Save…','MenuSelectedFcn',@(~,~)safe(@saveScene));
    uimenu(menu,'Text','Open…','MenuSelectedFcn',@(~,~)safe(@loadScene));
    if connected,setappdata(app.UIFigure,'WPDesignRefresh',@render);end
    % Testable public handles: no application/hardware callbacks hidden in tests.
    setappdata(win,'Scene',scene);setappdata(win,'Refresh',@render);setappdata(win,'Select',@selectIndex);
    render();fitView();

    function l=label(parent,text),l=uilabel(parent,'Text',text,'FontColor',fg);end
    function safe(action)
        try,action();catch ME
            if isgraphics(win),status.Text=ME.message;uialert(win,ME.message,'Design');end
        end
    end
    function checkpoint()
        undoStack{end+1}=scene.snapshot();if numel(undoStack)>30,undoStack(1)=[];end
        redoStack={};dirty=true;pathLines=[];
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
    function selectIndex(i),selected=i;render();end
    function pickObject(~,~)
        if isempty(objects.Value),selected=0;else,selected=str2double(objects.Value);end
        render();
    end
    function changeTool(~,~)
        mode=tool.Value;pending=[];show3D=false;viewButton.Text='3D';view(ax,2);render();
        if strcmp(mode,'Polygon'),status.Text='Click vertices · Enter to finish · Esc to cancel';
        elseif strcmp(mode,'Channel'),status.Text='Click A, then B';else,status.Text='Design';end
    end
    function p=point(),v=ax.CurrentPoint;p=v(1,1:2);end
    function canvasDown(~,~),beginPointer(0,'body');end
    function beginPointer(index,part)
        if show3D,return;end
        p=point();
        if ~strcmp(mode,'Select')
            pending(end+1,:)=p;
            if strcmp(mode,'Channel')&&size(pending,1)==2
                safe(@finishChannel);
            else,render();end
            return;
        end
        if strcmp(win.SelectionType,'extend')
            drag=struct('Kind','pan','Start',p,'XLim',ax.XLim,'YLim',ax.YLim);return;
        end
        selected=index;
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
    function pointerMove(~,~)
        if isempty(drag),return;end
        p=point();delta=p-drag.Start;
        if strcmp(drag.Kind,'pan'),ax.XLim=drag.XLim-delta(1);ax.YLim=drag.YLim-delta(2);return;end
        o=drag.Object;
        if strcmp(drag.Kind,'body')
            if strcmp(o.Kind,'polygon'),o.Polygon=translate(o.Polygon,delta);
            else,o.Points(:,1:2)=o.Points(:,1:2)+delta;end
        elseif strcmp(o.Kind,'channel')
            n=1+strcmp(drag.Kind,'b');other=3-n;
            if norm(p-o.Points(other,1:2))<1,return;end
            o.Points(n,1:2)=p;
        end
        scene.Objects{selected}=o;scene.touch();render();
    end
    function pointerUp(~,~),drag=[];end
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
        slider.Limits=[lo hi];slider.Value=scene.ViewZ;
    end
    function render()
        if ~isgraphics(win),return;end
        xl=ax.XLim;yl=ax.YLim;cla(ax);cla(sectionAx);hold(ax,'on');hold(sectionAx,'on');
        if images.Value&&~isempty(scene.Tiles)
            zs=cellfun(@(t)t.XYZ(3),scene.Tiles);nearest=min(abs(zs-scene.ViewZ));
            for ti=1:numel(scene.Tiles)
                t=scene.Tiles{ti};if abs(t.XYZ(3)-scene.ViewZ)>nearest+1e-6,continue;end
                if show3D,continue;end
                h=image(ax,'XData',t.XYZ(1)+[-1 1]*t.FOV(1)/2,'YData',t.XYZ(2)+[-1 1]*t.FOV(2)/2, ...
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
            end
            patch(sectionAx,'Vertices',v(:,[1 3]),'Faces',f,'FaceColor',color,'FaceAlpha',.08,'EdgeColor','none');
        end
        if ~isempty(pending),plot(ax,pending(:,1),pending(:,2),'-o','Color',accent,'HitTest','off');end
        yline(sectionAx,scene.ViewZ,'--','Color',accent);
        if show3D,view(ax,3);zlabel(ax,'Z (µm)');else,view(ax,2);end
        ax.YDir='normal';ax.XLim=xl;ax.YLim=yl;
        n=numel(scene.Objects);objects.Items=cellfun(@(o)o.Name,scene.Objects,'UniformOutput',false);
        objects.ItemsData=arrayfun(@num2str,1:n,'UniformOutput',false);
        if selected>0&&selected<=n,objects.Value=num2str(selected);end
        syncInspector();zedit.Value=scene.ViewZ;updateSlider();
        setappdata(win,'Dirty',dirty);drawnow limitrate;
    end
    function syncInspector()
        ids=fieldnames(fields);for j=1:numel(ids),fields.(ids{j}).Enable='off';end
        name.Enable='off';name.Value='';
        if selected<1||selected>numel(scene.Objects),return;end
        o=scene.Objects{selected};name.Enable='on';name.Value=o.Name;
        if strcmp(o.Kind,'channel')
            values=[o.Points(1,:) o.Points(2,:) o.Diameter];keys={'ax','ay','az','bx','by','bz','diameter'};
        else
            [v,~]=scene.mesh(selected);values=[min(v(:,3)) max(v(:,3))];keys={'bottom','top'};
        end
        for j=1:numel(keys),fields.(keys{j}).Value=values(j);fields.(keys{j}).Enable='on';end
    end
    function rename(),if selected<1,return;end;checkpoint();scene.Objects{selected}.Name=name.Value;scene.touch();render();end
    function editGeometry()
        if selected<1,return;end
        o=scene.Objects{selected};
        if strcmp(o.Kind,'channel')
            a=[fields.ax.Value fields.ay.Value fields.az.Value];b=[fields.bx.Value fields.by.Value fields.bz.Value];d=fields.diameter.Value;
            if norm(a(1:2)-b(1:2))<1||d<=0,error('WPDesign:Geometry','Use distinct XY endpoints and a positive diameter.');end
            checkpoint();o.Points=[a;b];o.Diameter=d;
        else
            zr=[fields.bottom.Value fields.top.Value];if diff(zr)<=0,error('WPDesign:Depth','Z max must exceed Z min.');end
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
    function toggle3D(),show3D=~show3D;if show3D,viewButton.Text='XY';else,viewButton.Text='3D';end;render();end
    function fitView()
        points=zeros(0,3);
        for i=1:numel(scene.Objects),v=scene.mesh(i);points=[points;v];end %#ok<AGROW>
        for i=1:numel(scene.Tiles),t=scene.Tiles{i};points=[points;t.XYZ+[-t.FOV/2 0];t.XYZ+[t.FOV/2 0]];end %#ok<AGROW>
        if isempty(points),return;end
        lo=min(points,[],1);hi=max(points,[],1);pad=max((hi-lo)*.08,10);
        ax.XLim=[lo(1)-pad(1) hi(1)+pad(1)];ax.YLim=[lo(2)-pad(2) hi(2)+pad(2)];ax.ZLim=[lo(3)-pad(3) hi(3)+pad(3)];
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
                width=str2double(answer{1});thickness=str2double(answer{2});validateattributes([width thickness],{'numeric'},{'finite','positive'});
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
        designScene=scene.snapshot();save(fullfile(folder,file),'designScene','-v7.3');dirty=false;status.Text='Saved';
    end
    function loadScene()
        if ~discardChanges(),return;end
        [file,folder]=uigetfile('*.mat','Open scene');if isequal(file,0),return;end
        value=load(fullfile(folder,file),'designScene');if ~isfield(value,'designScene'),error('WPDesign:Scene','No design scene in this file.');end
        checkpoint();scene.restore(value.designScene);selected=0;dirty=false;render();fitView();status.Text='Opened';
    end
    function captureLayer()
        metadata=saveScanImageMetadata(app);
        out=grab_and_save_with_metadata('HSI',app.hSI,'PositionMetadata',metadata);
        wpDesignAcceptCapture(app,out);dirty=true;render();fitView();
    end
    function review()
        if selected<1,error('WPDesign:Selection','Select an object.');end
        o=scene.Objects{selected};
        if strcmp(o.Kind,'channel')&&connected
            wpOpenChannelPlanner(app,o);status.Text='Channel opened for review';return;
        end
        [v,f]=scene.mesh(selected);
        value=inputdlg({'Z step (µm)','Contour spacing (µm)'},'Slice preview',1,{'5','1'});if isempty(value),return;end
        settings=cellfun(@str2double,value);validateattributes(settings,{'numeric'},{'finite','positive'});
        if (max(v(:,3))-min(v(:,3)))/settings(1)>2000,error('WPDesign:Size','Preview exceeds 2000 layers.');end
        layers=sliceTriangulationToScanPaths(triangulation(f,v),struct('zStep',settings(1),'xySpacing',settings(2)));
        preview=uifigure('Name','Contour preview | No execution','Position',[180 150 850 650]);pa=uiaxes(preview,'Position',[60 60 740 540]);hold(pa,'on');
        for j=1:numel(layers)
            p=layers(j).path;if isempty(p),continue;end
            plot3(pa,p(:,1),p(:,2),p(:,3),'Color',accent);
        end
        axis(pa,'equal');view(pa,3);pa.ZDir='reverse';xlabel(pa,'X (µm)');ylabel(pa,'Y (µm)');zlabel(pa,'Z (µm)');
        title(pa,'Contours only · volume raster execution not enabled');
        setappdata(preview,'Layers',layers);status.Text='Contour preview';
    end
    function tf=discardChanges()
        tf=true;if ~dirty,return;end
        choice=uiconfirm(win,'Discard unsaved changes?','Scene','Options',{'Discard','Cancel'},'DefaultOption',2,'CancelOption',2);
        tf=strcmp(choice,'Discard');
    end
    function closeWindow(~,~)
        if ~discardChanges(),return;end
        if connected&&isgraphics(app.UIFigure),setappdata(app.UIFigure,'WPDesignRefresh',[]);end
        delete(win);
    end
end
function value=onoff(tf),if tf,value='on';else,value='off';end,end
