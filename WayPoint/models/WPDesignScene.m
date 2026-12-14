classdef WPDesignScene < handle
    % Hardware-independent scene. All geometry uses sample XYZ in microns.
    properties
        Objects = {}
        Tiles = {}
        ViewZ = 0
        Revision = 0
    end
    methods
        function ensureCircleStyles(self)
            changed=false;
            for i=1:numel(self.Objects)
                o=self.Objects{i};if ~strcmp(o.Kind,'circle'),continue;end
                if ~isfield(o,'FillEnabled'),o.FillEnabled=false;changed=true;end
                if ~isfield(o,'StrokeEnabled'),o.StrokeEnabled=true;changed=true;end
                if ~isfield(o,'StrokeWidth_um'),o.StrokeWidth_um=0;changed=true;end
                self.Objects{i}=o;
            end
            if changed,self.touch();end
        end
        function setPolygonFill(self,index,fill)
            validateattributes(fill,{'logical'},{'scalar'});
            if ~strcmp(self.Objects{index}.Kind,'polygon'),error('WPDesign:Style','Select a polygon.');end
            self.Objects{index}.FillEnabled=fill;self.touch();
        end
        function setCircleStyle(self,index,fill,stroke,width)
            if ~strcmp(self.Objects{index}.Kind,'circle'),error('WPDesign:Style','Select a circle.');end
            validateattributes(fill,{'logical'},{'scalar'});validateattributes(stroke,{'logical'},{'scalar'});
            validateattributes(width,{'numeric'},{'scalar','real','finite','nonnegative'});
            self.Objects{index}.FillEnabled=fill;self.Objects{index}.StrokeEnabled=stroke;
            self.Objects{index}.StrokeWidth_um=width;self.touch();
        end
        function p=circleRegion(self,index)
            o=self.Objects{index};radius=o.Diameter/2;inner=0;
            if o.StrokeEnabled&&o.StrokeWidth_um>0
                radius=radius+o.StrokeWidth_um/2;
                if ~o.FillEnabled,inner=max(0,o.Diameter/2-o.StrokeWidth_um/2);end
            end
            theta=(0:95)'*2*pi/96;
            xy=o.Points(1:2)+radius*[cos(theta) sin(theta)];p=polyshape(xy(:,1),xy(:,2));
            if inner>0
                xy=o.Points(1:2)+inner*[cos(theta) sin(theta)];p=subtract(p,polyshape(xy(:,1),xy(:,2)));
            end
        end
        function index=addCircle(self,center,diameter,zrange)
            validateattributes(center,{'numeric'},{'size',[1 2],'finite','real'});
            validateattributes(diameter,{'numeric'},{'scalar','finite','positive','real'});
            validateattributes(zrange,{'numeric'},{'numel',2,'finite','real'});
            o=self.object('circle','Circle');o.ZRange=sort(zrange(:).');
            o.Points=[center mean(o.ZRange)];o.Diameter=diameter;
            self.Objects{end+1}=o;index=numel(self.Objects);self.touch();
        end
        function index=addChannel(self,a,b,diameter)
            validateattributes(a,{'numeric'},{'size',[1 3],'finite','real'});
            validateattributes(b,{'numeric'},{'size',[1 3],'finite','real'});
            validateattributes(diameter,{'numeric'},{'scalar','finite','positive'});
            if norm(a(1:2)-b(1:2))<1,error('WPDesign:Channel','Endpoints must be at least 1 um apart in XY.');end
            o=self.object('channel','Channel');o.Points=[a;b];o.Diameter=diameter;
            self.Objects{end+1}=o;index=numel(self.Objects);self.touch();
        end
        function index=addPolygon(self,xy,zrange,name)
            if nargin<4,name='Polygon';end
            validateattributes(xy,{'numeric'},{'2d','ncols',2,'real'});
            if any(isinf(xy),'all')||any(any(isnan(xy),2)&~all(isnan(xy),2))
                error('WPDesign:Polygon','Only paired NaN ring separators are permitted.');
            end
            validateattributes(zrange,{'numeric'},{'numel',2,'finite','real'});
            p=polyshape(xy(:,1),xy(:,2),'Simplify',true);
            if area(p)<=0,error('WPDesign:Polygon','Polygon area must be positive.');end
            o=self.object('polygon',name);o.Polygon=p;o.ZRange=sort(zrange(:).');
            self.Objects{end+1}=o;index=numel(self.Objects);self.touch();
        end
        function index=addMesh(self,v,f,name)
            validateattributes(v,{'numeric'},{'2d','ncols',3,'finite','real','nonempty'});
            validateattributes(f,{'numeric'},{'2d','ncols',3,'integer','positive','nonempty','<=',size(v,1)});
            o=self.object('mesh',name);o.Points=v;o.Faces=f;
            self.Objects{end+1}=o;index=numel(self.Objects);self.touch();
        end
        function setMeshFill(self,index,fill)
            validateattributes(fill,{'logical'},{'scalar'});
            if ~strcmp(self.Objects{index}.Kind,'mesh'),error('WPDesign:Style','Select a mesh.');end
            self.Objects{index}.FillEnabled=fill;self.touch();
        end
        function transform(self,index,translation,scale,angle)
            validateattributes(translation,{'numeric'},{'size',[1 3],'finite','real'});
            validateattributes(scale,{'numeric'},{'size',[1 3],'finite','positive'});
            validateattributes(angle,{'numeric'},{'scalar','finite','real'});
            o=self.Objects{index};[v,~]=self.mesh(index);c=(min(v,[],1)+max(v,[],1))/2;
            r=[cosd(angle) -sind(angle);sind(angle) cosd(angle)];
            if strcmp(o.Kind,'circle')
                if abs(scale(1)-scale(2))>1e-9,error('WPDesign:Scale','Use equal X/Y scaling to keep a circle circular.');end
                o.Points=o.Points+translation;o.Diameter=o.Diameter*scale(1);
                o.StrokeWidth_um=o.StrokeWidth_um*scale(1);
                o.ZRange=(o.ZRange-c(3))*scale(3)+c(3)+translation(3);
            elseif strcmp(o.Kind,'polygon')
                xy=o.Polygon.Vertices;xy=(xy-c(1:2)).*scale(1:2)*r.'+c(1:2)+translation(1:2);
                o.Polygon=polyshape(xy(:,1),xy(:,2));
                o.ZRange=(o.ZRange-c(3))*scale(3)+c(3)+translation(3);
            else
                v=(o.Points-c).*scale;v(:,1:2)=v(:,1:2)*r.';
                o.Points=v+c+translation;
                if strcmp(o.Kind,'channel')
                    if abs(scale(1)-scale(2))>1e-9||abs(scale(1)-scale(3))>1e-9
                        error('WPDesign:Scale','Use uniform channel scaling; edit diameter or endpoints separately.');
                    end
                    o.Diameter=o.Diameter*scale(1);
                end
            end
            self.Objects{index}=o;self.touch();
        end
        function [v,f]=mesh(self,index)
            o=self.Objects{index};
            switch o.Kind
                case 'mesh',v=o.Points;f=o.Faces;
                case {'polygon','circle'}
                    p=o.Polygon;
                    if strcmp(o.Kind,'circle')
                        p=self.circleRegion(index);
                    end
                    t=triangulation(p);xy=t.Points;n=size(xy,1);
                    if o.ZRange(1)==o.ZRange(2)
                        v=[xy repmat(o.ZRange(1),n,1)];f=t.ConnectivityList;return;
                    end
                    v=[xy repmat(o.ZRange(1),n,1);xy repmat(o.ZRange(2),n,1)];
                    f=[t.ConnectivityList(:,[3 2 1]);t.ConnectivityList+n];
                    edges=freeBoundary(t);f=[f;edges edges(:,2)+n;edges(:,1) edges(:,2)+n edges(:,1)+n];
                case 'channel'
                    d=o.Points(2,:)-o.Points(1,:);u=d/norm(d);basis=null(u);
                    theta=(0:47)'*2*pi/48;ring=o.Diameter/2*[cos(theta) sin(theta)]*basis.';
                    v=[ring+o.Points(1,:);ring+o.Points(2,:);o.Points];
                    a=(1:48)';b=[2:48 1]';
                    f=[a b b+48;a b+48 a+48;repmat(97,48,1) b a;repmat(98,48,1) a+48 b+48];
            end
        end
        function segments=section(self,index,z,v,f)
            if nargin<5,[v,f]=self.mesh(index);end
            segments=zeros(0,4);tol=1e-8;
            if z<min(v(:,3))-tol||z>max(v(:,3))+tol,return;end
            if max(v(:,3))-min(v(:,3))<=tol
                edges=freeBoundary(triangulation(f,v));
                segments=[v(edges(:,1),1:2) v(edges(:,2),1:2)];return;
            end
            faceZ=reshape(v(f(:),3),size(f));
            active=min(faceZ,[],2)<z+tol & max(faceZ,[],2)>z-tol;
            coplanar=all(abs(faceZ-z)<tol,2);
            for k=find(active & ~coplanar).'
                p=v(f(k,:),:);hits=zeros(0,2);
                for e=1:3
                    a=p(e,:);b=p(mod(e,3)+1,:);da=a(3)-z;db=b(3)-z;
                    if abs(da)<tol,hits(end+1,:)=a(1:2);end %#ok<AGROW>
                    if da*db<0,hits(end+1,:)=a(1:2)+(b(1:2)-a(1:2))*da/(da-db);end %#ok<AGROW>
                end
                if size(hits,1)<2,continue;end
                hits=uniquetol(hits,tol,'ByRows',true,'DataScale',1);
                if size(hits,1)==2,segments(end+1,:)=[hits(1,:) hits(2,:)];end %#ok<AGROW>
            end
        end
        function addTile(self,data,xyz,fov,key)
            validateattributes(data,{'numeric','logical'},{'nonempty','real','finite'});
            validateattributes(xyz,{'numeric'},{'numel',3,'finite','real'});
            validateattributes(fov,{'numeric'},{'numel',2,'finite','positive'});
            tile=struct('Data',data,'XYZ',xyz(:).','FOV',fov(:).','Key',char(key));
            for k=1:numel(self.Tiles)
                if strcmp(self.Tiles{k}.Key,tile.Key),self.Tiles{k}=tile;self.touch();return;end
            end
            self.Tiles{end+1}=tile;self.touch();
        end
        function recipe = scanSettings(self,index,defaults)
            settings=struct;
            if index>0 && isfield(self.Objects{index},'ScanSettings'),settings=self.Objects{index}.ScanSettings;end
            recipe=wpDesignScanRecipe(settings,defaults);
        end

        function group = scanGroup(self,index)
            group = '';
            if isfield(self.Objects{index},'ScanGroup')
                group = self.Objects{index}.ScanGroup;
            end
        end

        function setScanSettings(self,index,recipe)
            recipe=wpDesignScanRecipe(recipe);
            group = self.scanGroup(index);
            members = index;
            if ~isempty(group)
                members = find(arrayfun(@(k)strcmp(self.scanGroup(k),group),1:numel(self.Objects)));
            end
            for k = members
                self.Objects{k}.ScanSettings = recipe;
            end
            self.touch();
        end

        function groupScanSettings(self,indices,recipe)
            recipe=wpDesignScanRecipe(recipe);
            group = tempname;
            for k = indices(:).'
                self.Objects{k}.ScanGroup = group;
                self.Objects{k}.ScanSettings = recipe;
            end
            self.touch();
        end

        function ungroupScanSettings(self,indices)
            for k = indices(:).'
                self.Objects{k}.ScanGroup = '';
            end
            self.touch();
        end

        function value=snapshot(self)
            value=struct('Version',1,'Objects',{self.Objects},'Tiles',{self.Tiles},'ViewZ',self.ViewZ);
        end
        function restore(self,value)
            if ~isstruct(value)||~isscalar(value)||~isfield(value,'Version')||value.Version~=1|| ...
                    ~all(isfield(value,{'Objects','Tiles','ViewZ'}))||~iscell(value.Objects)||~iscell(value.Tiles)
                error('WPDesign:Scene','Unsupported scene file.');
            end
            validateattributes(value.ViewZ,{'numeric'},{'scalar','finite','real'});
            % Validate in a temporary scene before replacing the live scene.
            tmp=WPDesignScene;
            for k=1:numel(value.Objects)
                o=value.Objects{k};
                switch o.Kind
                    case 'circle',tmp.addCircle(o.Points(1,1:2),o.Diameter,o.ZRange);
                    case 'channel',tmp.addChannel(o.Points(1,:),o.Points(2,:),o.Diameter);
                    case 'polygon',tmp.addPolygon(o.Polygon.Vertices,o.ZRange,o.Name);
                    case 'mesh',tmp.addMesh(o.Points,o.Faces,o.Name);
                    otherwise,error('WPDesign:Scene','Unknown object kind.');
                end
                tmp.Objects{end}.Name=char(o.Name);
                if isfield(o,'ScanSettings'), tmp.Objects{end}.ScanSettings=o.ScanSettings; end
                if isfield(o,'ScanGroup'), tmp.Objects{end}.ScanGroup=o.ScanGroup; end
                if strcmp(o.Kind,'circle')
                    fill=false;stroke=true;width=0;
                    if isfield(o,'FillEnabled'),fill=o.FillEnabled;end
                    if isfield(o,'StrokeEnabled'),stroke=o.StrokeEnabled;end
                    if isfield(o,'StrokeWidth_um'),width=o.StrokeWidth_um;end
                    tmp.setCircleStyle(numel(tmp.Objects),fill,stroke,width);
                elseif strcmp(o.Kind,'polygon')&&isfield(o,'FillEnabled')
                    tmp.setPolygonFill(numel(tmp.Objects),o.FillEnabled);
                elseif strcmp(o.Kind,'mesh')&&isfield(o,'FillEnabled')
                    tmp.setMeshFill(numel(tmp.Objects),o.FillEnabled);
                end
            end
            for k=1:numel(value.Tiles)
                t=value.Tiles{k};tmp.addTile(t.Data,t.XYZ,t.FOV,t.Key);
            end
            self.Objects=tmp.Objects;self.Tiles=tmp.Tiles;self.ViewZ=value.ViewZ;self.touch();
        end
        function touch(self),self.Revision=self.Revision+1;end
    end
    methods (Static,Access=private)
        function o=object(kind,name)
            o=struct('Kind',kind,'Name',name,'Points',[],'Faces',[],'Polygon',polyshape(),'ZRange',[],'Diameter',[], ...
                'FillEnabled',false,'StrokeEnabled',true,'StrokeWidth_um',0);
        end
    end
end
