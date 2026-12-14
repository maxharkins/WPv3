from pathlib import Path
p=Path('app/helpers/wpDesignAblationPanel.m');s=p.read_text(encoding="utf-8");needle="zA.Tag='DesignObjectZA';";insert="""meshAnchor=uidropdown(settings,'Items',{'Min Z','Max Z'},'ItemsData',{'min','max'}, ...
    'Value','min','Tag','DesignMeshAnchorChoice','ValueChangedFcn',@changeMeshAnchor,'Visible','off');
meshAnchor.Layout.Row=12;meshAnchor.Layout.Column=2;
meshMode=uidropdown(settings,'Items',{'Filled volume','Contours only'},'ItemsData',[1 0], ...
    'Value',0,'Tag','DesignMeshMode','ValueChangedFcn',@edit,'Visible','off');
meshMode.Layout.Row=13;meshMode.Layout.Column=2;
meshSetup=uibutton(settings,'Text','Mesh setup...','Tag','DesignMeshSetup', ...
    'ButtonPushedFcn',@editMesh,'Visible','off');
meshSetup.Layout.Row=15;meshSetup.Layout.Column=[1 2];
settings.RowHeight=[settings.RowHeight {30}];
""";assert needle in s;s=s.replace(needle,insert+needle,1)
needle="            if mesh,zALabel.Text='Min Z (\u00b5m)';end";replacement="""            if mesh
                if isempty(selectionKey)||selectionKey(1)~=index,meshAnchor.Value='min';end
                zBLabel.Text='Z anchor';diameterLabel.Text='Mesh slicing';
                if strcmp(meshAnchor.Value,'min'),zALabel.Text='Min Z (um)';else,zALabel.Text='Max Z (um)';end
            else,diameterLabel.Text='Diameter (um)';end""";assert needle in s;s=s.replace(needle,replacement)
s=s.replace("zALabel.Text='Min Z (\ufffdm)'","zALabel.Text='Min Z (um)'").replace("zALabel.Text='Max Z (\ufffdm)'","zALabel.Text='Max Z (um)'");p.write_text(s,encoding="utf-8")
