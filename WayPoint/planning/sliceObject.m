function [plan, stagePath] = sliceObject(object, cfg, options)
%SLICEOBJECT Build reusable scanning geometry and cornered raster paths.
% Meshes retain their occupied physical Z layers. Polygons and binary images
% produce one template at Z=0; extrusion/Z placement is a separate operation.
% Tiles(t).PathsXY_um{k} is relative to Tiles(t).XY at Tiles(t).Z(k).
% cfg.Scanning.BlankBeamInLargeJumps controls the per-segment laser mask.
% This function performs no hardware execution.
% Tiles(t).PathInfo{k} retains raster/connector metadata for PathsXY_um{k}.
% JumpThreshold_um defaults to cfg.Scanning.JumpThreshold_um, or 5 µm.
    arguments
        object (1,1) struct
        cfg (1,1) struct
        options.FieldSize_um = []
        options.JumpThreshold_um = []
    end
    kind=validatestring(object.Kind,{'mesh','polygon','image','circle','channel','rectangle'});
    if ismember(kind,{'circle','channel','rectangle'})
        error('WPSlice:Primitive','%s requires its dedicated analytic path generator.',kind);
    end
    settings=object.ScanSettings;
    fieldSize=options.FieldSize_um;
    if isempty(fieldSize)
        % Use the session objective explicitly, rather than a global preference.
        profile=wpObjectiveProfile(cfg.ObjectiveId);
        if isempty(profile.Coefficient_um)
            error('WPSlice:Calibration','The selected objective has no FOV calibration.');
        end
        fieldSize=profile.Coefficient_um/cfg.Scanning.Zoom;
    end
    validateattributes(fieldSize,{'numeric'},{'scalar','real','finite','positive'});
    pitch=settings.scan_hatch_spacing_um;
    validateattributes(pitch,{'numeric'},{'scalar','real','finite','positive'});
    threshold=5;blankJumps=false;
    if isfield(cfg,'Scanning')
        if isfield(cfg.Scanning,'JumpThreshold_um')
            threshold=cfg.Scanning.JumpThreshold_um;
        end
        if isfield(cfg.Scanning,'BlankBeamInLargeJumps')
            blankJumps=cfg.Scanning.BlankBeamInLargeJumps;
        end
    end
    if ~isempty(options.JumpThreshold_um),threshold=options.JumpThreshold_um;end
    validateattributes(threshold,{'numeric'},{'scalar','real','finite','nonnegative'});
    if strcmp(kind,'mesh')
        [slices,cleanup]=slice3DObject(object); %#ok<ASGLU>
        % The returned plan owns in-memory geometry, not this temporary file.
        plan=getStagePlan(slices,fieldSize,settings.scan_tile_overlap_um,'volume');
        originY=slices.Header.Origin_um(2);
        plan.IsExtrusionTemplate=false;
    else
        [rectangles,originY]=templateRectangles(object,settings.slice_xy_resolution_um);
        layer=struct('Z',0,'Rectangles',rectangles);
        plan=getStagePlan(layer,fieldSize,settings.scan_tile_overlap_um,'volume');
        plan.IsExtrusionTemplate=true;
    end
    % Generate each occupied layer independently. The shared physical hatch
    % origin keeps row phase consistent when geometry crosses FOV boundaries.
    for t=1:numel(plan.Tiles)
        tile=plan.Tiles(t);
        paths=cell(size(tile.Z));orders=paths;pathInfo=paths;
        for k=1:numel(tile.Z)
            rects=tile.RectanglesCenterWH_um{k};
            [~,order]=get2DHamiltonianPath(rects(:,1:2));
            [paths{k},pathInfo{k}]=getRectangleRasterPath(rects(order,:),pitch,[], ...
                HatchOriginY=originY-tile.XY(2), ...
                JumpThreshold_um=threshold,BlankBeamInLargeJumps=blankJumps);
            orders{k}=order;
        end
        plan.Tiles(t).PathsXY_um=paths;
        plan.Tiles(t).RectangleOrders=orders;
        plan.Tiles(t).PathInfo=pathInfo;
    end
    stagePath=zeros(0,2);
    if ~isempty(plan.Tiles),stagePath=vertcat(plan.Tiles.XY);end
    plan.ObjectKind=kind;
end

function [rectangles,originY] = templateRectangles(object,resolution)
% Convert occupied cells to horizontal runs without constructing a 3D volume.
    validateattributes(resolution,{'numeric'},{'scalar','real','finite','positive'});
    isImage=strcmp(object.Kind,'image');
    if isImage
        mask=object.Data;
        validateattributes(mask,{'numeric','logical'},{'2d','real','finite','nonsparse'});
        if any(mask(:)~=0 & mask(:)~=1)
            error('WPSlice:BinaryMask','Image Data must be a binary mask containing only 0 and 1.');
        end
        validateattributes(object.FOV,{'numeric'},{'vector','numel',2,'finite','positive'});
        validateattributes(object.XYZ,{'numeric'},{'vector','numel',3,'finite','real'});
        if isempty(mask),rectangles=zeros(0,4);originY=object.XYZ(2);return;end
        % Image row 1 is the top; XY denotes the physical image center.
        mask=flipud(logical(mask));
        nx=size(mask,2);ny=size(mask,1);
        spacing=reshape(double(object.FOV),1,2)./[nx ny];
        origin=reshape(double(object.XYZ(1:2)),1,2)-reshape(double(object.FOV),1,2)/2;
    else
        polygon=object.Polygon;
        if ~isa(polygon,'polyshape') || ~isscalar(polygon)
            error('WPSlice:Polygon','Polygon must be a scalar polyshape.');
        end
        vertices=polygon.Vertices;vertices=vertices(all(isfinite(vertices),2),:);
        if isempty(vertices),rectangles=zeros(0,4);originY=0;return;end
        origin=min(vertices,[],1);extent=max(vertices,[],1)-origin;
        nx=ceil(extent(1)/resolution);ny=ceil(extent(2)/resolution);
        spacing=[resolution resolution];
    end
    originY=origin(2);runs=cell(ny,1);
    for row=1:ny
        if isImage
            occupied=mask(row,:);
        else
            % Sample cell centers, respecting polyshape holes and islands.
            x=origin(1)+((0:nx-1)+.5)*spacing(1);
            y=origin(2)+(row-.5)*spacing(2);
            occupied=reshape(isinterior(polygon,x,repmat(y,size(x))),1,[]);
        end
        edges=diff([false occupied false]);
        first=find(edges==1)-1;last=find(edges==-1)-1;
        xmin=origin(1)+first(:)*spacing(1);xmax=origin(1)+last(:)*spacing(1);
        ymin=repmat(origin(2)+(row-1)*spacing(2),numel(first),1);
        runs{row}=[xmin ymin xmax ymin+spacing(2)];
    end
    rectangles=vertcat(runs{:});
    if isempty(rectangles),rectangles=zeros(0,4);end
end
