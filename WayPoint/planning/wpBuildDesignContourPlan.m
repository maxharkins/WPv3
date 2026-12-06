function plan=wpBuildDesignContourPlan(scene,index,cfg)
% Plan contours and raster fills with independent tiled scans.
    scene.ensureCircleStyles();
    positive={'ZStep_um','BeamWaist_um','FOV_um','Zoom'};
    for k=1:numel(positive),validateattributes(cfg.(positive{k}),{'numeric'},{'scalar','real','finite','positive'});end
    if isfield(cfg,'ScanSpeed_mm_s'),timingField='ScanSpeed_mm_s';else,timingField='Dwell_s';end
    validateattributes(cfg.(timingField),{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(cfg.Power_pct,{'numeric'},{'scalar','finite','>=',0,'<=',100});
    validateattributes(cfg.BeamOverlap,{'numeric'},{'scalar','finite','>=',0,'<=',.9});
    cfg.AllowUnsyncedBeam=logical(cfg.AllowUnsyncedBeam);
    spacing=cfg.BeamWaist_um*(1-cfg.BeamOverlap);
    if isfield(cfg,'XYResolution_um'),spacing=cfg.XYResolution_um;end
    validateattributes(spacing,{'numeric'},{'scalar','real','finite','positive'});
    span=min(cfg.FOV_um,1000)-10;
    if span<=0,error('WPDesign:FOV','Calibrated FOV must exceed 10 um.');end
    if ~isfield(cfg,'TileOverlap_um'),cfg.TileOverlap_um=0;end
    validateattributes(cfg.TileOverlap_um,{'numeric'},{'scalar','real','finite','>=',0,'<',span});
    pitch=span-cfg.TileOverlap_um;
    [v,f]=scene.mesh(index);lo=min(v,[],1);hi=max(v,[],1);
    n=ceil((hi(3)-lo(3))/cfg.ZStep_um)+1;
    if n>2000,error('WPDesign:Size','Contour plan exceeds 2000 Z planes.');end
    zs=linspace(hi(3),lo(3),n);tiles=struct('XY',{},'Z',{},'Segments',{});
    keys=containers.Map('KeyType','char','ValueType','double');total=0;lengthUm=0;
    % Split at the midpoint of each overlap so the seam is exposed once.
    count=1+ceil(max(0,hi(1:2)-lo(1:2)-span)/pitch);
    if any(count>1000),error('WPDesign:Size','Contour plan exceeds 1000 tiles along one axis.');end
    origin=(lo(1:2)+hi(1:2))/2-count*pitch/2;
    o=scene.Objects{index};areaSegments=[];styledCircle=false;rasterFill=false;
    checkRasterTurns=false;
    polygonFill=strcmp(o.Kind,'polygon')&&isfield(o,'FillEnabled')&&o.FillEnabled;
    if strcmp(o.Kind,'circle')
        rasterFill=o.FillEnabled;
        styledCircle=o.FillEnabled||~o.StrokeEnabled||o.StrokeWidth_um>0;
        if styledCircle,areaSegments=wpDesignCircleAreaSegments(o,cfg);end
    elseif polygonFill
        rasterFill=true;
        areaSegments=polygonRasterSegments(o.Polygon,spacing);
        checkRasterTurns=~isConvexPolygon(o.Polygon);
    end
    % A vertical extrusion has the same XY exposure on every plane.
    repeatedSection=any(strcmp(o.Kind,{'polygon','circle'}));
    plannedPlanes=numel(zs);
    if repeatedSection,plannedPlanes=1;end
    for zi=1:plannedPlanes
        if styledCircle||polygonFill,seg=areaSegments;else,seg=scene.section(index,zs(zi),v,f);end
        % Remove repeated triangle-edge intersections, including reversal.
        reverse=seg(:,1)>seg(:,3)|(seg(:,1)==seg(:,3)&seg(:,2)>seg(:,4));
        seg(reverse,:)=seg(reverse,[3 4 1 2]);
        if ~isempty(seg),seg=uniquetol(seg,1e-8,'ByRows',true,'DataScale',1);end
        for j=1:size(seg,1)
            a=seg(j,1:2);b=seg(j,3:4);delta=b-a;len=norm(delta);
            if len<1e-8,continue;end
            cuts=[0 1];
            for d=1:2
                if abs(delta(d))<1e-12,continue;end
                first=max(1,ceil((min(a(d),b(d))-origin(d))/pitch));
                last=min(count(d)-1,floor((max(a(d),b(d))-origin(d))/pitch));
                grid=origin(d)+(first:last)*pitch;
                cuts=[cuts (grid-a(d))/delta(d)]; %#ok<AGROW>
            end
            cuts=unique(cuts);cuts=cuts(cuts>=0&cuts<=1);
            for ci=1:numel(cuts)-1
                p=a+cuts(ci)*delta;q=a+cuts(ci+1)*delta;
                if norm(q-p)<1e-8,continue;end
                cellIndex=min(count-1,max(0,floor(((p+q)/2-origin)/pitch)));key=sprintf('%d,%d',cellIndex);
                if ~isKey(keys,key)
                    ti=numel(tiles)+1;if ti>1000,error('WPDesign:Size','Contour plan exceeds 1000 XY tiles.');end
                    keys(key)=ti;tiles(ti)=struct('XY',origin+(cellIndex+.5)*pitch,'Z',[],'Segments',{{}});
                end
                ti=keys(key);layer=find(abs(tiles(ti).Z-zs(zi))<1e-9,1);
                if isempty(layer),layer=numel(tiles(ti).Z)+1;tiles(ti).Z(layer)=zs(zi);tiles(ti).Segments{layer}=zeros(0,4);end
                local=[p-tiles(ti).XY q-tiles(ti).XY];
                if any(abs(local)>cfg.FOV_um/2-4.9),error('WPDesign:FOV','Contour exceeds calibrated tile bounds.');end
                tiles(ti).Segments{layer}(end+1,:)=local;total=total+1;lengthUm=lengthUm+norm(q-p);
                if total>1e6,error('WPDesign:Size','Contour plan exceeds one million strokes.');end
            end
        end
    end
    if total==0,error('WPDesign:Empty','The object has no contour at the planned Z planes.');end
    strokes=0;
    for ti=1:numel(tiles)
        tiles(ti).StrokePaths=cell(size(tiles(ti).Z));tiles(ti).StrokeEdges=cell(size(tiles(ti).Z));
        for zi=1:numel(tiles(ti).Z)
            segments=tiles(ti).Segments{zi};
            if rasterFill
                segments=sortrows(segments,2);
                path=wpChannelRasterPath(segments);
                turns=vecnorm(path(3:2:end,:)-path(2:2:end-2,:),2,2);
                split=false(size(turns));
                % A convex polygon clipped to a tile remains convex. Skip
                % line clipping there, including turns along its boundary.
                if checkRasterTurns
                    for j=find(turns>1e-8).'
                        turn=path(2*j:2*j+1,:)+tiles(ti).XY;
                        [~,outside]=intersect(o.Polygon,turn);
                        split(j)=any(vecnorm(diff(outside),2,2)>1e-8);
                    end
                end
                stops=[find(split);size(segments,1)];
                starts=[1;stops(1:end-1)+1];
                paths=arrayfun(@(a,b)path(2*a-1:2*b,:),starts,stops,'UniformOutput',false);
                counts=stops-starts+1;
                lengthUm=lengthUm+sum(turns(~split));
            else
                [paths,counts]=wpDesignContourStrokes(segments,Inf);
            end
            tiles(ti).StrokePaths{zi}=paths;tiles(ti).StrokeEdges{zi}=counts;strokes=strokes+numel(paths);
        end
    end
    if repeatedSection
        total=total*numel(zs);lengthUm=lengthUm*numel(zs);strokes=strokes*numel(zs);
        if total>1e6,error('WPDesign:Size','Contour plan exceeds one million strokes.');end
        for ti=1:numel(tiles)
            tiles(ti).Z=zs;
            tiles(ti).Segments=repmat(tiles(ti).Segments,size(zs));
            tiles(ti).StrokePaths=repmat(tiles(ti).StrokePaths,size(zs));
            tiles(ti).StrokeEdges=repmat(tiles(ti).StrokeEdges,size(zs));
        end
    end
    plan=struct('Version',1,'A',lo,'B',hi,'Config',cfg,'Tiles',tiles,'Segments',total, ...
        'Length_um',lengthUm,'ExposedLength_um',lengthUm,'Sampling_um',spacing, ...
        'BlankBetweenSegments',true,'Strokes',strokes,'Description','Design contour only; blanked between independent strokes', ...
        'DesignObject',scene.Objects{index});
    if polygonFill
        plan.Description='Filled polygon with raster turns clipped to the polygon';
    elseif rasterFill
        plan.Description='Filled circle with serpentine raster per tile and Z plane';
    elseif styledCircle
        plan.Description='Circle stroke area; blanked between concentric passes';
    end
end

function convex=isConvexPolygon(polygon)
    convex=false;
    if polygon.NumRegions~=1||polygon.NumHoles~=0,return;end
    vertices=polygon.Vertices;
    edges=diff([vertices;vertices(1,:)],1,1);
    next=edges([2:end 1],:);
    turns=edges(:,1).*next(:,2)-edges(:,2).*next(:,1);
    convex=all(turns>=0)||all(turns<=0);
end

function segments=polygonRasterSegments(polygon,spacing)
    pieces=regions(polygon);
    rows={};
    for i=1:numel(pieces)
        piece=pieces(i);
        [x,y]=boundingbox(piece);
        n=max(1,ceil(diff(y)/spacing));
        if numel(rows)+n>1e6,error('WPDesign:Size','Polygon fill exceeds one million raster rows.');end
        margin=max(1,spacing);
        for scanY=y(1)+((1:n)-.5)*(diff(y)/n)
            inside=intersect(piece,[x(1)-margin scanY;x(2)+margin scanY]);
            if size(inside,1)<2,continue;end
            a=inside(1:end-1,:);b=inside(2:end,:);
            keep=abs(a(:,1)-b(:,1))>1e-8;
            rows{end+1,1}=[a(keep,:) b(keep,:)]; %#ok<AGROW>
        end
    end
    segments=vertcat(zeros(0,4),rows{:});
end
