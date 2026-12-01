function plan=wpBuildDesignContourPlan(scene,index,cfg)
% Outline exposure only. Independent finite strokes never bridge gaps.
    scene.ensureCircleStyles();
    positive={'ZStep_um','BeamWaist_um','FOV_um','Dwell_s','Zoom'};
    for k=1:numel(positive),validateattributes(cfg.(positive{k}),{'numeric'},{'scalar','real','finite','positive'});end
    validateattributes(cfg.Power_pct,{'numeric'},{'scalar','finite','>=',0,'<=',100});
    validateattributes(cfg.BeamOverlap,{'numeric'},{'scalar','finite','>=',0,'<=',.9});
    cfg.AllowUnsyncedBeam=logical(cfg.AllowUnsyncedBeam);
    spacing=cfg.BeamWaist_um*(1-cfg.BeamOverlap);span=min(cfg.FOV_um,1000)-10;
    if span<=0,error('WPDesign:FOV','Calibrated FOV must exceed 10 um.');end
    [v,~]=scene.mesh(index);lo=min(v,[],1);hi=max(v,[],1);
    n=ceil((hi(3)-lo(3))/cfg.ZStep_um)+1;
    if n>2000,error('WPDesign:Size','Contour plan exceeds 2000 Z planes.');end
    zs=linspace(hi(3),lo(3),n);tiles=struct('XY',{},'Z',{},'Segments',{});
    keys=containers.Map('KeyType','char','ValueType','double');total=0;lengthUm=0;
    % Place a small object in one tile centered on its actual bounds.
    origin=(lo(1:2)+hi(1:2))/2-max(1,ceil((hi(1:2)-lo(1:2))/span))*span/2;
    o=scene.Objects{index};circleArea=[];styledCircle=false;
    if strcmp(o.Kind,'circle')
        styledCircle=o.FillEnabled||~o.StrokeEnabled||o.StrokeWidth_um>0;
        if styledCircle,circleArea=wpDesignCircleAreaSegments(o,cfg);end
    end
    for zi=1:numel(zs)
        if styledCircle,seg=circleArea;else,seg=scene.section(index,zs(zi));end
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
                grid=origin(d)+(ceil((min(a(d),b(d))-origin(d))/span):floor((max(a(d),b(d))-origin(d))/span))*span;
                cuts=[cuts (grid-a(d))/delta(d)]; %#ok<AGROW>
            end
            cuts=unique(cuts);cuts=cuts(cuts>=0&cuts<=1);
            for ci=1:numel(cuts)-1
                p=a+cuts(ci)*delta;q=a+cuts(ci+1)*delta;
                if norm(q-p)<1e-8,continue;end
                cellIndex=floor(((p+q)/2-origin)/span);key=sprintf('%d,%d',cellIndex);
                if ~isKey(keys,key)
                    ti=numel(tiles)+1;if ti>1000,error('WPDesign:Size','Contour plan exceeds 1000 XY tiles.');end
                    keys(key)=ti;tiles(ti)=struct('XY',origin+(cellIndex+.5)*span,'Z',[],'Segments',{{}});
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
            [paths,counts]=wpDesignContourStrokes(tiles(ti).Segments{zi},Inf);
            tiles(ti).StrokePaths{zi}=paths;tiles(ti).StrokeEdges{zi}=counts;strokes=strokes+numel(paths);
        end
    end
    plan=struct('Version',1,'A',lo,'B',hi,'Config',cfg,'Tiles',tiles,'Segments',total, ...
        'Length_um',lengthUm,'ExposedLength_um',lengthUm,'Sampling_um',spacing, ...
        'BlankBetweenSegments',true,'Strokes',strokes,'Description','Design contour only; blanked between independent strokes', ...
        'DesignObject',scene.Objects{index});
    if styledCircle,plan.Description='Circle fill/stroke area; blanked between concentric passes';end
end
