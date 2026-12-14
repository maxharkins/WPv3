function [points,fill,accepted]=wpDesignMeshDialog(points,faces,name,centerXY,z,fill,anchor)
% Staged mesh placement/orientation editor; Cancel never changes the scene.
    if nargin<7,anchor='min';end
    accepted=false;source=points;placed=points;
    win=uifigure('Name',['Mesh setup | ' char(name)],'Tag','WPDesignMeshSetup', ...
        'Position',[160 120 1000 650],'WindowStyle','modal','UserData',false);
    guard=dialogCleanup(win); %#ok<NASGU>
    root=uigridlayout(win,[1 2]);root.ColumnWidth={'1x',290};
    ax=uiaxes(root);axis(ax,'equal');view(ax,3);ax.ZDir='reverse';
    xlabel(ax,'X (um)');ylabel(ax,'Y (um)');zlabel(ax,'Z (um)');
    grid=uigridlayout(root,[12 2]);grid.ColumnWidth={'1x',120};
    grid.RowHeight={28,28,28,28,28,32,28,60,'1x',32,32,32};
    x=number(1,'Center X (um)',centerXY(1),'DesignMeshX');
    y=number(2,'Center Y (um)',centerXY(2),'DesignMeshY');
    label(3,'Z anchor');pick=uidropdown(grid,'Items',{'Min Z','Max Z'},'ItemsData',{'min','max'}, ...
        'Value',anchor,'Tag','DesignMeshAnchor','ValueChangedFcn',@changeAnchor);pick.Layout.Row=3;pick.Layout.Column=2;
    depth=number(4,'Anchor Z (um)',z,'DesignMeshZ');
    scale=number(5,'Uniform scale',1,'DesignMeshScale');scale.Limits=[realmin Inf];
    rotation=uibutton(grid,'Text','3D rotation / lay flat...','Tag','DesignMeshRotate','ButtonPushedFcn',@rotate);
    rotation.Layout.Row=6;rotation.Layout.Column=[1 2];
    label(7,'Slice mode');mode=uidropdown(grid,'Items',{'Filled volume','Contours only'},'ItemsData',[1 0], ...
        'Value',double(fill),'Tag','DesignMeshFill');mode.Layout.Row=7;mode.Layout.Column=2;
    info=uilabel(grid,'Text','','WordWrap','on','Tag','DesignMeshBounds');info.Layout.Row=8;info.Layout.Column=[1 2];
    hint=uilabel(grid,'Text','Min/Max Z uses sample coordinates (+Z down). Exactly one face is anchored; height is preserved. Scaling and rotation are previewed before Apply.', ...
        'WordWrap','on');hint.Layout.Row=9;hint.Layout.Column=[1 2];
    apply=uibutton(grid,'Text','Apply','Tag','DesignMeshApply','ButtonPushedFcn',@accept);apply.Layout.Row=11;apply.Layout.Column=[1 2];
    cancel=uibutton(grid,'Text','Cancel','Tag','DesignMeshCancel','ButtonPushedFcn',@(~,~)finish());cancel.Layout.Row=12;cancel.Layout.Column=[1 2];
    win.CloseRequestFcn=@(~,~)finish();refresh();setappdata(win,'Ready',true);waitfor(win,'UserData',true);
    if accepted,points=placed;fill=logical(mode.Value);end
    deleteDialog(win);clear guard;
    function h=number(row,text,value,tag)
        label(row,text);h=uieditfield(grid,'numeric','Value',value,'Tag',tag,'ValueChangedFcn',@(~,~)refresh());
        h.Layout.Row=row;h.Layout.Column=2;
    end
    function label(row,text)
        h=uilabel(grid,'Text',text);h.Layout.Row=row;h.Layout.Column=1;
    end
    function refresh()
        c=(min(source,[],1)+max(source,[],1))/2;
        placed=wpPlaceDesignMesh((source-c)*scale.Value+c,[x.Value y.Value],anchor,depth.Value);
        cla(ax);patch(ax,'Vertices',placed,'Faces',faces,'FaceColor',[.2 .7 .8],'FaceAlpha',.4,'EdgeColor',[.25 .35 .4]);
        axis(ax,'equal');view(ax,3);ax.ZDir='reverse';
        lo=min(placed,[],1);hi=max(placed,[],1);
        info.Text=sprintf('Size: %.3g x %.3g x %.3g um\nZ range: %.4g to %.4g um',hi-lo,lo(3),hi(3));
        drawnow limitrate nocallbacks;
    end
    function changeAnchor(~,~)
        anchor=pick.Value;
        if strcmp(anchor,'min'),depth.Value=min(placed(:,3));else,depth.Value=max(placed(:,3));end
        refresh();
    end
    function rotate(~,~)
        [next,didApply]=rotate3DGui(source,'Title',['Rotate: ' char(name)],'Faces',faces,'UseScatter',false);
        if didApply,source=next;refresh();end
    end
    function accept(~,~)
        refresh();accepted=true;finish();
    end
    function finish()
        win.UserData=true;
    end
end
function guard=dialogCleanup(fig)
    guard=onCleanup(@()deleteDialog(fig));
end
function deleteDialog(fig)
    if isgraphics(fig),delete(fig);end
end
