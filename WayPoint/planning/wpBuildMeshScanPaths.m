function obj = wpBuildMeshScanPaths(obj, app)
% Build per-tile STL raster paths without depending on a reloaded Stacks class.

    if isempty(obj.MeshEdgeLayers)
        error('MeshEdgeLayers is empty. Did you slice the STL first?');
    end


    % Redo the slice triangulation to scan paths since its pretty
    % fast and we want to make the z step size is still used.
    cfg = struct();
    rasterSpacing_um = wpRasterSpacingFromBeamWaist(app.Settings.BeamWaistDiameter_um);
    cfg.xySpacing = rasterSpacing_um;                   % µm
    cfg.zStep     = app.Settings.QuantFactorZ_um;       % µm
    cfg.verbose   = true;

    T = triangulation(app.hMask.hTri.ConnectivityList, app.hMask.hTri.BasePoints);

    layers = sliceTriangulationToScanPaths(T, cfg);
    overlap=0;
    if (isstruct(app) && isfield(app,'Tile_Overlap_Edit_Field')) || ...
            (isobject(app) && isprop(app,'Tile_Overlap_Edit_Field'))
        overlap=app.Tile_Overlap_Edit_Field.Value;
    end
    policy='configured';
    if isfield(app.Settings,'MeshOverlapExposure'), policy=char(app.Settings.MeshOverlapExposure); end
    if ~any(strcmp(policy,{'once','configured'}))
        error('WPScan:MeshExposurePolicy','MeshOverlapExposure must be once or configured.');
    end

    % StagePath is world XY; raster contours and BasePoints are local.
    % Remove the mask translation before clipping, then keep playback
    % coordinates relative to each tile center (never add world XY).
    localCenters = obj.StagePath(:,1:2) - app.hMask.Position(1:2);
    layout='adaptive';
    if isfield(app.Settings,'MeshStagePlanner'), layout=char(app.Settings.MeshStagePlanner); end
    if ~any(strcmp(layout,{'grid','adaptive'}))
        error('WPScan:MeshTileLayout','MeshStagePlanner must be grid or adaptive.');
    end
    if strcmp(layout,'adaptive')
        % Match existing filled-contour raster semantics conservatively:
        % union every contour over every generated Z, never only mesh vertices.
        region=polyshape();
        for zIdx=1:numel(layers)
            for cIdx=1:numel(layers(zIdx).contours)
                p=layers(zIdx).contours{cIdx};
                p=p([true;any(diff(p,1,1)~=0,2)],:);
                if size(p,1)>1 && isequal(p(1,:),p(end,:)), p(end,:)=[]; end
                if size(p,1)>=3
                    region=union(region,polyshape(p(:,1),p(:,2)));
                end
            end
        end
        startXY=[];
        if ((isstruct(app) && isfield(app,'hStage')) || ...
                (isobject(app) && isprop(app,'hStage'))) && ~isempty(app.hStage)
            pos=app.hStage.Position;
            if numel(pos)>=2 && all(isfinite(pos(1:2)))
                startXY=pos(1:2)-app.hMask.Position(1:2);
            end
        end
        [localCenters,coverage]=wpPlanAdaptiveStageCoverage(region,app.Settings.FOVSize_um,overlap,startXY);
        fprintf('Adaptive ablation: %d fields, %.1f um stage travel, uncovered area %.3g um^2\n', ...
            coverage.tileCount,coverage.routeLength_um,coverage.uncoveredArea_um2);
    end
    numTiles = size(localCenters,1);
    numZ = numel(layers);
    scanPaths = cell(numTiles,1);
    scanMeta = cell(numTiles,1);
    zLevels = nan(numZ,1);
    for t = 1:numTiles
        scanPaths{t} = cell(numZ,1);
        scanMeta{t} = cell(numZ,1);
    end
    for zIdx = 1:numZ
        zLevels(zIdx) = layers(zIdx).z;
        segs = contoursToScanSegments(layers(zIdx).contours, rasterSpacing_um);
        if isempty(localCenters)
            tilePaths=cell(0,1);
        else
            tilePaths = wpTileMeshRasterSegments(segs, localCenters, app.Settings.FOVSize_um,layout,policy,overlap);
        end
        for t = 1:numTiles
            scanPaths{t}{zIdx} = tilePaths{t};
            scanMeta{t}{zIdx} = zeros(size(tilePaths{t},1),1);
        end
        fprintf('STL layer %d / %d clipped across %d tiles\n',zIdx,numZ,numTiles);
    end
    occupied=cellfun(@(tile)any(~cellfun(@isempty,tile)),scanPaths);
    scanPaths=scanPaths(occupied); scanMeta=scanMeta(occupied);
    localCenters=localCenters(occupied,:); numTiles=size(localCenters,1);
    obj.MeshEdgeLayers = layers;
    obj.ScanPaths = scanPaths;
    obj.ScanMeta = scanMeta;
    obj.ArbitraryZs = repmat({zLevels},numTiles,1);
    wpValidateMeshPlayback(obj);
    % Publish only a complete validated plan, in world XY exactly once.
    obj.StagePath=[localCenters+app.hMask.Position(1:2),zeros(numTiles,1)];
    if ((isstruct(app) && isfield(app,'aPath')) || (isobject(app) && isprop(app,'aPath'))) && ~isempty(app.aPath)
        app.aPath.Coordinates=obj.StagePath;
    end
end
