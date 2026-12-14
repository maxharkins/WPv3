function plan=wpBuildDesignMeshPlan(scene,index,cfg)
% Filled STL volumes use isolated Python geometry by default.
% The MATLAB implementation remains available explicitly for comparison.
    if ~isfield(cfg,'MeshSlicer')||strcmpi(cfg.MeshSlicer,'python')
        plan=wpBuildPythonMeshPlan(scene,index,cfg);return;
    end
    if ~strcmpi(cfg.MeshSlicer,'matlab'),error('WPDesign:MeshSlicer','Unknown mesh slicer.');end
    o=scene.Objects{index};v=o.Points;f=o.Faces;
    edges=sort([f(:,[1 2]);f(:,[2 3]);f(:,[3 1])],2);
    [~,~,group]=unique(edges,'rows');counts=accumarray(group,1);
    if any(counts~=2)
        error('WPDesign:OpenMesh','Filled-volume slicing requires a closed manifold STL. Repair the mesh or select Contours only.');
    end
    validateattributes(cfg.ZStep_um,{'numeric'},{'scalar','positive','finite'});
    lo=min(v,[],1);hi=max(v,[],1);height=hi(3)-lo(3);
    if height<=1e-8,error('WPDesign:MeshVolume','A filled mesh must have nonzero Z thickness.');end
    n=ceil(height/cfg.ZStep_um)+1;
    if n>2000,error('WPDesign:Size','Volume plan exceeds 2000 Z planes.');end
    zs=linspace(hi(3),lo(3),n);
    epsilon=min(height/4,max(height*1e-8,1e-7));
    probes=min(hi(3)-epsilon,max(lo(3)+epsilon,zs));
    spacing=cfg.BeamWaist_um*(1-cfg.BeamOverlap);
    if isfield(cfg,'XYResolution_um'),spacing=cfg.XYResolution_um;end
    sliceCfg=struct('xySpacing',spacing,'zStep',cfg.ZStep_um,'zPlanes',probes,'keepOpen',false,'contoursOnly',true);
    layers=sliceTriangulationToScanPaths(triangulation(f,v),sliceCfg);
    tiles=struct('XY',{},'Z',{},'Segments',{},'StrokePaths',{},'StrokeEdges',{});
    keys=containers.Map('KeyType','char','ValueType','double');total=0;lengthUm=0;strokes=0;
    repairedPlanes=false(1,n);
    for zi=1:n
        region=polyshape();
        for k=1:numel(layers(zi).contours)
            xy=layers(zi).contours{k};
            % Stitching closes rings explicitly; discard repeated near-corners
            % before constructing the region, including end-plane slivers.
            tol=max(1e-6,max(hi-lo)*1e-8);
            xy=xy([true;vecnorm(diff(xy),2,2)>tol],:);
            if size(xy,1)>1&&norm(xy(1,:)-xy(end,:))<=tol,xy(end,:)=[];end
            while size(xy,1)>3
                before=xy-xy([end 1:end-1],:);after=xy([2:end 1],:)-xy;
                cross=before(:,1).*after(:,2)-before(:,2).*after(:,1);
                redundant=abs(cross)<=tol*(vecnorm(before,2,2)+vecnorm(after,2,2)) & sum(before.*after,2)>=0;
                if ~any(redundant),break;end
                xy(redundant,:)=[];
            end
            if size(xy,1)<3,continue;end
            [ring,repaired]=wpMeshSlicePolygon(xy);
            repairedPlanes(zi)=repairedPlanes(zi)||repaired;
            region=xor(region,ring); % Even/odd nesting retains holes and islands.
        end
        if isempty(region.Vertices)||area(region)<=0,continue;end
        slice=WPDesignScene;id=slice.addPolygon(region.Vertices,[zs(zi) zs(zi)],o.Name);slice.setPolygonFill(id,true);
        part=wpBuildDesignContourPlan(slice,id,cfg);
        total=total+part.Segments;lengthUm=lengthUm+part.ExposedLength_um;strokes=strokes+part.Strokes;
        for ti=1:numel(part.Tiles)
            t=part.Tiles(ti);key=sprintf('%.8f,%.8f',t.XY);
            if ~isKey(keys,key)
                i=numel(tiles)+1;keys(key)=i;
                if isempty(tiles),tiles=t;else,tiles(i)=t;end
            else
                i=keys(key);tiles(i).Z=[tiles(i).Z t.Z];
                tiles(i).Segments=[tiles(i).Segments t.Segments];
                tiles(i).StrokePaths=[tiles(i).StrokePaths t.StrokePaths];
                tiles(i).StrokeEdges=[tiles(i).StrokeEdges t.StrokeEdges];
            end
        end
        if numel(tiles)>1000||total>1e6,error('WPDesign:Size','Volume plan exceeds 1000 XY fields or one million raster segments.');end
    end
    if isempty(tiles),error('WPDesign:Empty','The mesh produced no filled cross sections.');end
    if any(repairedPlanes)
        warning('WPDesign:MeshSliceRepair', ...
            ['Repaired intersecting or duplicate STL slice edges on %d of %d Z planes. ' ...
             'Review the filled slice preview before playback.'],nnz(repairedPlanes),n);
    end
    plan=struct('Version',1,'A',lo,'B',hi,'Config',cfg,'Tiles',tiles,'Segments',total, ...
        'Length_um',lengthUm,'ExposedLength_um',lengthUm,'Sampling_um',spacing, ...
        'BlankBetweenSegments',true,'Strokes',strokes,'Description','Filled STL volume; blanked between independent raster paths', ...
        'DesignObject',o,'RepairedSliceZ_um',zs(repairedPlanes));
    plan=wpEnableContinuousPlan(plan);
end
