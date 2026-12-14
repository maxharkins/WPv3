function plan = getStagePlan(geometry, fieldSize, overlap, scanType, zLevels, startXY)
% Plan stage fields, occupied Z levels, and local regions; no galvo paths.
% geometry: Nx4 physical bounds, struct layers with Z and Rectangles, or the
% native slice result (FilePath). Native pixels become cell-edge bounds using
% the file origin/spacing; coordinates are already in the object's world frame.
% Extrusion uses Nx4 geometry repeated at zLevels. Volume uses per-layer Z.
% Mosaics cover the geometry bounding box and capture all requested zLevels.
% Tiles contain XY (world), Z, and Rectangles (tile-local bounds per Z).
% RectanglesCenterWH_um contains the same clipped geometry as [centerX centerY width height],
% in microns relative to each field center, one cell per occupied Z level.
    if nargin<5,zLevels=[];end
    if nargin<6,startXY=[];end
    scanType=validatestring(scanType,{'extrusion','volume','mosaic','mosaic-stack'});
    layers=struct('Z',{},'Rectangles',{});
    if isstruct(geometry)&&isscalar(geometry)&&isfield(geometry,'FilePath')
        header=readSliceRectangles(geometry.FilePath);
        readSliceRectangles(geometry.FilePath,@consumeLayer);
    elseif isstruct(geometry)
        if ~all(isfield(geometry,{'Z','Rectangles'}))
            error('WPPlan:Layers','Layers need Z and Rectangles fields.');
        end
        layers=geometry;
    else
        geometry=validateRectangles(geometry);
        layers=struct('Z',0,'Rectangles',geometry);
    end
    allRectangles=zeros(0,4);
    for i=1:numel(layers)
        validateattributes(layers(i).Z,{'numeric'},{'scalar','real','finite'});
        layers(i).Rectangles=validateRectangles(layers(i).Rectangles);
        allRectangles=[allRectangles;layers(i).Rectangles]; %#ok<AGROW>
    end
    isMosaic=ismember(scanType,{'mosaic','mosaic-stack'});
    if ~strcmp(scanType,'volume')
        validateattributes(zLevels,{'numeric'},{'vector','real','finite','nonempty'});
        zLevels=reshape(zLevels,1,[]);
        if numel(unique(zLevels))~=numel(zLevels),error('WPPlan:ZLevels','Z levels must be unique.');end
        if strcmp(scanType,'mosaic')&&numel(zLevels)~=1
            error('WPPlan:ZLevels','A 2D mosaic needs exactly one Z level.');
        end
        if strcmp(scanType,'extrusion')
            if numel(layers)~=1,error('WPPlan:Extrusion','An extrusion needs one XY layer.');end
            layers=repmat(layers,1,numel(zLevels));
            for i=1:numel(layers),layers(i).Z=zLevels(i);end
        end
    elseif ~isempty(zLevels)
        error('WPPlan:ZLevels','Volume Z levels come from its layers.');
    elseif numel(unique([layers.Z]))~=numel(layers)
        error('WPPlan:ZLevels','Volume layers must have unique Z levels.');
    end
    layout='adaptive';coverageGeometry=allRectangles;
    if isMosaic
        layout='grid';
        if ~isempty(allRectangles)
            coverageGeometry=[min(allRectangles(:,1:2),[],1) max(allRectangles(:,3:4),[],1)];
        end
    end
    [centers,coverage]=getStageCoverage(coverageGeometry,fieldSize,overlap,layout,startXY);
    tiles=repmat(struct('XY',zeros(1,2),'Z',[],'Rectangles',{{}},'RectanglesCenterWH_um',{{}}),size(centers,1),1);
    for t=1:numel(tiles),tiles(t).XY=centers(t,:);end
    if isMosaic
        for t=1:numel(tiles)
            tiles(t).Z=zLevels;
            tiles(t).Rectangles=repmat({[-1 -1 1 1]*fieldSize/2},1,numel(zLevels));
            tiles(t).RectanglesCenterWH_um=repmat({[0 0 fieldSize fieldSize]},1,numel(zLevels));
        end
    else
        for i=1:numel(layers)
            [clipped,~,centerWH]=getTileRectangles(layers(i).Rectangles,centers,fieldSize,overlap);
            for t=1:numel(tiles)
                if isempty(clipped{t}),continue;end
                tiles(t).Z(end+1)=layers(i).Z;
                tiles(t).Rectangles{end+1}=clipped{t};
                tiles(t).RectanglesCenterWH_um{end+1}=centerWH{t};
            end
        end
        tiles=tiles(arrayfun(@(tile)~isempty(tile.Z),tiles));
    end
    plan=struct('Type',scanType,'Layout',layout,'FieldSize_um',fieldSize, ...
        'Overlap_um',overlap,'Tiles',tiles,'Coverage',coverage);
    plan.Coverage.TileCount=numel(tiles);
    function consumeLayer(layer,pixels)
        p=double(pixels);spacing=header.XYSpacing_um;origin=header.Origin_um(1:2);
        lo=p(:,1:2)*spacing+origin;
        rectangles=[lo lo+p(:,3:4)*spacing];
        layers(end+1)=struct('Z',layer.Z_um,'Rectangles',rectangles);
    end
end
