from pathlib import Path
p=Path('app/helpers/wpDesignMeshDialog.m');s=p.read_text().replace('name,centerXY,z,fill)','name,centerXY,z,fill,anchor)',1).replace("accepted=false;source=points;anchor='min';placed=points;", "if nargin<7,anchor='min';end\n    accepted=false;source=points;placed=points;");p.write_text(s)
p=Path('geometry/transforms/applyScaleRotateAndCenter.m');s=p.read_text().replace("error('Import cancelled by user.');","error('WPImport:Cancelled','Import cancelled by user.');");p.write_text(s)
p=Path('app/helpers/wpOpenDesignWorkspace.m');s=p.read_text();old="""                meshData=parseSTLFile(path);
                answer=inputdlg({'Microns per STL unit'},'STL units',1,{'1'});if isempty(answer),return;end
                factor=str2double(answer{1});validateattributes(factor,{'numeric'},{'scalar','finite','positive'});
                v=meshData.xyz*factor;v=v-(min(v,[],1)+max(v,[],1))/2+[mean(ax.XLim) mean(ax.YLim) scene.ViewZ];
                checkpoint();selected=scene.addMesh(v,meshData.faces,file);""";new="""                if ~importSTL(path),return;end""";assert old in s;s=s.replace(old,new)
anchor='    function saveScene()';insert="""    function accepted=importSTL(path)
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
""";assert anchor in s;s=s.replace(anchor,insert+anchor);s=s.replace("setappdata(win,'DesignController',design);","setappdata(win,'DesignController',design);\n    setappdata(win,'ImportSTL',@importSTL);");p.write_text(s)
p=Path('app/helpers/wpDesignAblationPanel.m');s=p.read_text();s=s.replace("overlap = field(settings,14,'Tile overlap (µm)',10,[0 Inf]);", """overlap = field(settings,14,'Tile overlap (µm)',10,[0 Inf]);
meshAnchor=uidropdown(settings,'Items',{'Min Z','Max Z'},'ItemsData',{'min','max'}, ...
    'Value','min','Tag','DesignMeshAnchorChoice','ValueChangedFcn',@changeMeshAnchor,'Visible','off');
meshAnchor.Layout.Row=12;meshAnchor.Layout.Column=2;
meshMode=uidropdown(settings,'Items',{'Filled volume','Contours only'},'ItemsData',[1 0], ...
    'Value',0,'Tag','DesignMeshMode','ValueChangedFcn',@edit,'Visible','off');
meshMode.Layout.Row=13;meshMode.Layout.Column=2;
meshSetup=uibutton(settings,'Text','Mesh setup...','Tag','DesignMeshSetup', ...
    'ButtonPushedFcn',@editMesh,'Visible','off');
meshSetup.Layout.Row=15;meshSetup.Layout.Column=[1 2];
settings.RowHeight=[settings.RowHeight {30}];""")
s=s.replace("zB.Visible=onOff(planar||channel);zBLabel.Visible=zB.Visible;", "zB.Visible=onOff(planar||channel);zBLabel.Visible=onOff(planar||channel||mesh);\n        meshAnchor.Visible=onOff(mesh);meshMode.Visible=onOff(mesh);meshSetup.Visible=onOff(mesh);")
s=s.replace("diameter.Visible=onOff(channel);diameterLabel.Visible=diameter.Visible;", "diameter.Visible=onOff(channel);diameterLabel.Visible=onOff(channel||mesh);")
s=s.replace("if mesh,zALabel.Text='Min Z (µm)';end", """if mesh
                if isempty(selectionKey)||selectionKey(1)~=index,meshAnchor.Value='min';end
                zBLabel.Text='Z anchor';diameterLabel.Text='Mesh slicing';
                if strcmp(meshAnchor.Value,'min'),zALabel.Text='Min Z (µm)';else,zALabel.Text='Max Z (µm)';end
            else,diameterLabel.Text='Diameter (µm)';end""")
s=s.replace("zA.Value=min(object.Points(:,3));", """if strcmp(meshAnchor.Value,'min'),zA.Value=min(object.Points(:,3));else,zA.Value=max(object.Points(:,3));end
                meshMode.Value=double(isfield(object,'FillEnabled')&&object.FillEnabled);""")
s=s.replace("if any(src==[zA,zB,diameter])", "if isequal(src,meshMode)\n                scene.setMeshFill(selected,logical(meshMode.Value));\n            elseif any(src==[zA,zB,diameter])")
s=s.replace("object.Points(:,3) = object.Points(:,3)+(zA.Value-min(object.Points(:,3)));", """center=(min(object.Points,[],1)+max(object.Points,[],1))/2;
                        object.Points=wpPlaceDesignMesh(object.Points,center(1:2),meshAnchor.Value,zA.Value);""")
needle='    function recipe = readRecipe()';insert="""    function changeMeshAnchor(~,~)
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

""";assert needle in s;s=s.replace(needle,insert+needle);p.write_text(s)
