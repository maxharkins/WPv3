function plan = wpBuildChannelPlan(a,b,cfg)
% Circular cylinder joining 3-D endpoints, clipped by perpendicular end caps.
% XY is in controller coordinates; Z is absolute ScanImage sample Z (um).
    validateattributes(a,{'numeric'},{'real','finite','numel',3});
    validateattributes(b,{'numeric'},{'real','finite','numel',3});
    a=a(:).'; b=b(:).';
    fields={'Diameter_um','BeamWaist_um','ZStep_um','FOV_um','Dwell_s'};
    for i=1:numel(fields), validateattributes(cfg.(fields{i}),{'numeric'},{'scalar','real','finite','positive'}); end
    validateattributes(cfg.TileOverlap,{'numeric'},{'scalar','>=',0,'<=',0.5});
    validateattributes(cfg.BeamOverlap,{'numeric'},{'scalar','>=',0,'<=',0.9});
    validateattributes(cfg.Power_pct,{'numeric'},{'scalar','real','finite','>=',0,'<=',100});
    delta=b(1:2)-a(1:2); L=norm(delta);
    if L<1, error('WPChannel:Length','Select two different XY positions at least 1 um apart.'); end
    u=delta/L; n=[-u(2),u(1)]; k=(b(3)-a(3))/L; r=cfg.Diameter_um/2;
    fov=min(cfg.FOV_um,1000); span=fov-2*r-10;
    if span<=0, error('WPChannel:FOV','Diameter must be at least 10 um smaller than the calibrated FOV.'); end
    step=cfg.BeamWaist_um*(1-cfg.BeamOverlap);
    if cfg.Diameter_um/step*cfg.Dwell_s>0.5
        error('WPChannel:Duration','A raster line would exceed 0.5 seconds. Reduce dwell or diameter.');
    end
    cap=r*abs(k)/sqrt(1+k*k); low=-cap; high=L+cap;
    count=max(1,ceil(max(0,high-low-span)/(span*(1-cfg.TileOverlap)))+1);
    if count>1000, error('WPChannel:Size','Plan exceeds 1000 tiles.'); end
    if count==1, centers=(low+high)/2; else, centers=linspace(low+span/2,high-span/2,count); end
    nz=ceil((abs(b(3)-a(3))+2*r)/cfg.ZStep_um)+1;
    ns=ceil((high-low)/step)+1;
    if nz*ns>2e6, error('WPChannel:Size','Sampling exceeds two million raster candidates; increase spacing.'); end
    zs=linspace(max(a(3),b(3))+r,min(a(3),b(3))-r,nz);
    stations=linspace(low,high,ns);
    tiles=repmat(struct('XY',[],'Z',[],'Segments',{{}}),count,1); total=0; lengthUm=0;
    for ti=1:count
        xy=a(1:2)+centers(ti)*u; tiles(ti).XY=xy;
        ss=stations(stations>=centers(ti)-span/2-1e-8 & stations<=centers(ti)+span/2+1e-8);
        for zi=1:numel(zs)
            z=zs(zi); q=(ss+k*(z-a(3)))/(1+k*k);
            width2=r*r-(z-a(3)-k*ss).^2/(1+k*k);
            use=q>=-1e-9 & q<=L+1e-9 & width2>1e-10;
            s=ss(use); widths=sqrt(max(0,width2(use)));
            if isempty(s), continue; end
            mid=a(1:2)+s(:)*u;
            left=mid-widths(:)*n-xy; right=mid+widths(:)*n-xy;
            seg=[left right];
            if any(abs(seg)>fov/2+1e-6,'all'), error('WPChannel:Geometry','Generated path exceeds FOV.'); end
            tiles(ti).Z(end+1)=z;
            tiles(ti).Segments{end+1}=seg;
            total=total+size(seg,1); lengthUm=lengthUm+sum(2*widths);
        end
    end
    if total==0, error('WPChannel:Sampling','No interior samples. Reduce Z spacing or beam spacing.'); end
    plan=struct('Version',1,'A',a,'B',b,'Config',cfg,'Tiles',tiles, ...
        'Length_um',norm(b-a),'Segments',total,'ExposedLength_um',lengthUm, ...
        'Sampling_um',step,'Description','Circular 3-D cylinder with perpendicular end caps; overlapping XY tiles');
end
