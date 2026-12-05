function segments=wpDesignCircleAreaSegments(o,cfg)
% Beam-center sweeps cover the disk or the centered stroke band.
    if ~o.FillEnabled&&~o.StrokeEnabled,error('WPDesign:Style','Enable Fill or Stroke for this circle.');end
    radius=o.Diameter/2;beamRadius=cfg.BeamWaist_um/2;outer=radius;inner=0;
    if o.StrokeEnabled
        width=o.StrokeWidth_um;
        if width==0,width=cfg.BeamWaist_um;end
        if width<cfg.BeamWaist_um-1e-9&&~o.FillEnabled
            error('WPDesign:StrokeWidth','Stroke width must be at least the beam diameter. Width 0 uses one beam-width contour.');
        end
        outer=radius+width/2;
        if ~o.FillEnabled,inner=max(0,radius-width/2);end
    end
    largest=outer-beamRadius;
    if largest<=0,error('WPDesign:CircleSize','Filled circle must be larger than the beam diameter.');end
    if inner>0,smallest=inner+beamRadius;else,smallest=min(beamRadius/2,largest);end
    if smallest>largest+1e-9,error('WPDesign:StrokeWidth','The beam does not fit inside the requested stroke.');end
    spacing=cfg.BeamWaist_um*(1-cfg.BeamOverlap);
    if isfield(cfg,'XYResolution_um'),spacing=cfg.XYResolution_um;end
    if o.FillEnabled
        % Keep nonzero chords at the poles and include a center row.
        extent=largest-min(1e-6,largest/2);
        halfCount=ceil(extent/spacing);
        if 2*halfCount+1>10000,error('WPDesign:Size','Circle needs more than 10000 raster rows; increase beam spacing.');end
        y=linspace(-extent,extent,2*halfCount+1).';
        halfWidth=sqrt((largest-y).*(largest+y));
        segments=[-halfWidth y halfWidth y]+repmat(o.Points(1:2),1,2);
        return;
    end
    count=ceil(max(0,largest-smallest)/spacing)+1;
    if count>10000,error('WPDesign:Size','Circle needs more than 10000 concentric passes; increase beam spacing.');end
    radii=linspace(largest,min(smallest,largest),count);segments=zeros(0,4);
    for r=radii
        % Limit chord error while retaining a smooth circle at microscope scale.
        errorUm=min(.01,cfg.BeamWaist_um*.02);n=max(96,ceil(pi/acos(max(-1,1-errorUm/r))));
        if ~isfinite(n)||n>1e6,error('WPDesign:Size','Circle resolution is too dense.');end
        theta=(0:n)'*2*pi/n;xy=o.Points(1:2)+r*[cos(theta) sin(theta)];xy(end,:)=xy(1,:);
        segments=[segments;xy(1:end-1,:) xy(2:end,:)]; %#ok<AGROW>
        if size(segments,1)>1e6,error('WPDesign:Size','Circle needs more than one million contour edges.');end
    end
end
