function mosaic = wpBuildChannelMosaic(plan,zoom,overlap,fullZ,zstep)
    validateattributes(zoom,{'numeric'},{'scalar','real','finite','>=',1});
    validateattributes(overlap,{'numeric'},{'scalar','>=',0,'<=',0.5});
    validateattributes(zstep,{'numeric'},{'scalar','real','finite','positive'});
    fov=wpImagingFOV(zoom);r=plan.Config.Diameter_um/2;
    stride=fov*(1-overlap);
    if isfield(plan.Config,'TileOverlap_um')
        overlapUm=plan.Config.TileOverlap_um;
        validateattributes(overlapUm,{'numeric'},{'real','finite','scalar','>=',0,'<',min(fov)});
        stride=fov-overlapUm;
        overlap=overlapUm./fov;
    end
    lo=min(plan.A(1:2),plan.B(1:2))-r;hi=max(plan.A(1:2),plan.B(1:2))+r;
    count=max(1,ceil(max(0,hi-lo-fov)./stride)+1);
    if prod(count)>1000,error('WPChannel:MosaicSize','Mosaic exceeds 1000 XY tiles.');end
    axes=cell(1,2);
    for j=1:2
        if count(j)==1,axes{j}=mean([lo(j) hi(j)]);else,axes{j}=linspace(lo(j)+fov(j)/2,hi(j)-fov(j)/2,count(j));end
    end
    xy=zeros(prod(count),2);i=0;
    for row=1:count(2)
        cols=1:count(1);if mod(row,2)==0,cols=fliplr(cols);end
        for col=cols,i=i+1;xy(i,:)=[axes{1}(col) axes{2}(row)];end
    end
    % A native multi-volume GRAB repeats one fixed Z series at every XY.
    % Include the center-depth span even for tilted channels; fullZ also
    % includes the channel radius above/below that span.
    zlo=min(plan.A(3),plan.B(3));zhi=max(plan.A(3),plan.B(3));
    if fullZ,zlo=zlo-r;zhi=zhi+r;end
    if isfield(plan.Config,'ScanImageZ_um')
        zs=plan.Config.ScanImageZ_um;
        validateattributes(zs,{'numeric'},{'real','finite','vector','nonempty'});
    else
        zs=linspace(zhi,zlo,ceil((zhi-zlo)/zstep)+1);
    end
    z=repmat({zs},size(xy,1),1);
    if sum(cellfun(@numel,z))>20000,error('WPChannel:MosaicSize','Mosaic exceeds 20000 slices. Increase imaging Z spacing.');end
    mosaic=struct('XY',xy,'Z',{z},'Zoom',zoom,'FOV_um',fov,'Overlap',overlap,'Region_um',[lo hi]);
end
