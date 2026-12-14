function plan = wpBuildChannelPlan(a,b,cfg)
    if ~isfield(cfg,'AllowUnsyncedBeam'),cfg.AllowUnsyncedBeam=true;end
% Circular cylinder joining 3-D endpoints, clipped by perpendicular end caps.
% XY is in controller coordinates; Z is absolute ScanImage sample Z (um).
    validateattributes(a,{'numeric'},{'real','finite','numel',3});
    validateattributes(b,{'numeric'},{'real','finite','numel',3});
    a=a(:).'; b=b(:).';
    fields={'Diameter_um','BeamWaist_um','ZStep_um','FOV_um'};
    for i=1:numel(fields), validateattributes(cfg.(fields{i}),{'numeric'},{'scalar','real','finite','positive'}); end
    splitOverlap=isfield(cfg,'TileOverlap_um');
    if ~splitOverlap,validateattributes(cfg.TileOverlap,{'numeric'},{'scalar','>=',0,'<=',0.5});end
    validateattributes(cfg.BeamOverlap,{'numeric'},{'scalar','>=',0,'<=',0.9});
    if isfield(cfg,'ScanSpeed_mm_s'),timingField='ScanSpeed_mm_s';else,timingField='Dwell_s';end
    validateattributes(cfg.(timingField),{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(cfg.Power_pct,{'numeric'},{'scalar','real','finite','>=',0,'<=',100});
    delta=b(1:2)-a(1:2); L=norm(delta);
    if L<1, error('WPChannel:Length','Select two different XY positions at least 1 um apart.'); end
    u=delta/L; n=[-u(2),u(1)]; k=(b(3)-a(3))/L; r=cfg.Diameter_um/2;
    fov=cfg.FOV_um; span=fov-2*r-10;
    if span<=0, error('WPChannel:FOV','Diameter must be at least 10 um smaller than the calibrated FOV.'); end
    step=cfg.BeamWaist_um*(1-cfg.BeamOverlap);
    if isfield(cfg,'XYResolution_um'),step=cfg.XYResolution_um;end
    validateattributes(step,{'numeric'},{'scalar','real','finite','positive'});
    if isfield(cfg,'ScanSpeed_mm_s'),lineTime=cfg.Diameter_um/(1000*cfg.ScanSpeed_mm_s);
    else,lineTime=cfg.Diameter_um/step*cfg.Dwell_s;end
    if lineTime>0.5
        error('WPChannel:Duration','A raster line would exceed 0.5 seconds. Reduce dwell or diameter.');
    end
    cap=r*abs(k)/sqrt(1+k*k); low=-cap; high=L+cap;
    if splitOverlap
        validateattributes(cfg.TileOverlap_um,{'numeric'},{'scalar','real','finite','>=',0,'<',span});
        pitch=span-cfg.TileOverlap_um;
    else
        pitch=span*(1-cfg.TileOverlap);
    end
    count=ceil(max(0,high-low-span)/pitch)+1;
    if count>1000, error('WPChannel:Size','Plan exceeds 1000 tiles.'); end
    if count==1, centers=(low+high)/2; else, centers=linspace(low+span/2,high-span/2,count); end
    zRadius=r;
    if splitOverlap,zRadius=r/hypot(1,k);end
    nz=ceil((abs(b(3)-a(3))+2*zRadius)/cfg.ZStep_um)+1;
    if splitOverlap,nz=max(3,nz);end % The two tangent planes alone contain no area.
    ns=ceil((high-low)/step)+1;
    if splitOverlap,ns=2*ceil(r/step)+1;end
    if nz*ns>2e6, error('WPChannel:Size','Sampling exceeds two million raster candidates; increase spacing.'); end
    zs=linspace(max(a(3),b(3))+zRadius,min(a(3),b(3))-zRadius,nz);
    if splitOverlap
        stations=linspace(-r,r,ns).';
        edges=[low (centers(1:end-1)+centers(2:end))/2 high];
    else
        stations=linspace(low,high,ns);
    end
    tiles=repmat(struct('XY',[],'Z',[],'Segments',{{}}),count,1); total=0; lengthUm=0;
    for ti=1:count
        xy=a(1:2)+centers(ti)*u; tiles(ti).XY=xy;
        if ~splitOverlap
            ss=stations(stations>=centers(ti)-span/2-1e-8 & stations<=centers(ti)+span/2+1e-8);
        end
        for zi=1:numel(zs)
            z=zs(zi);
            if splitOverlap
                seg=longitudinalSlice(stations,z-a(3),k,r,L,edges(ti:ti+1),centers(ti),u,n);
            else
                q=(ss+k*(z-a(3)))/(1+k*k);
                width2=r*r-(z-a(3)-k*ss).^2/(1+k*k);
                use=q>=-1e-9 & q<=L+1e-9 & width2>1e-10;
                s=ss(use); widths=sqrt(max(0,width2(use)));
                mid=a(1:2)+s(:)*u;
                seg=[mid-widths(:)*n-xy mid+widths(:)*n-xy];
            end
            if isempty(seg),continue;end
            if any(abs(seg)>fov/2+1e-6,'all'), error('WPChannel:Geometry','Generated path exceeds FOV.'); end
            tiles(ti).Z(end+1)=z;
            tiles(ti).Segments{end+1}=seg;
            total=total+size(seg,1);
            if splitOverlap
                lengthUm=lengthUm+sum(vecnorm(diff(wpChannelRasterPath(seg)),2,2));
            else
                lengthUm=lengthUm+sum(2*widths);
            end
        end
    end
    if total==0, error('WPChannel:Sampling','No interior samples. Reduce Z spacing or beam spacing.'); end
    if splitOverlap,tiles=tiles(~cellfun(@isempty,{tiles.Z}));end
    plan=struct('Version',1,'A',a,'B',b,'Config',cfg,'Tiles',tiles, ...
        'Length_um',norm(b-a),'Segments',total,'ExposedLength_um',lengthUm, ...
        'Sampling_um',step,'Strokes',sum(arrayfun(@(tile)numel(tile.Z),tiles)), ...
        'Description','Filled circular 3-D cylinder with perpendicular end caps and tiled raster layers');
    plan=wpEnableContinuousPlan(plan);
end

function seg=longitudinalSlice(offset,dz,slope,radius,lengthUm,edges,center,u,n)
% Intersect each axis-parallel sweep with the curved wall, end caps and tile.
    slopeScale=hypot(1,slope);
    allowance=slopeScale*sqrt(max(0,radius^2-offset.^2));
    first=max(edges(1),-slope*dz);
    last=min(edges(2),lengthUm*slopeScale^2-slope*dz);
    if abs(slope)<eps
        use=allowance-abs(dz)>1e-8;
    else
        middle=dz/slope;
        halfWidth=allowance/abs(slope);
        first=max(first,middle-halfWidth);
        last=min(last,middle+halfWidth);
        use=last-first>1e-8;
    end
    first=first+zeros(size(offset));last=last+zeros(size(offset));
    use=use & last-first>1e-8;
    across=offset(use)*n;
    seg=[(first(use)-center)*u+across (last(use)-center)*u+across];
end
