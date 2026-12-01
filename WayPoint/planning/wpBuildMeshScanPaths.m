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

    % StagePath is world XY; raster contours and BasePoints are local.
    % Remove the mask translation before clipping, then keep playback
    % coordinates relative to each tile center (never add world XY).
    localCenters = obj.StagePath(:,1:2) - app.hMask.Position(1:2);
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
        tilePaths = wpTileMeshRasterSegments(segs, localCenters, app.Settings.FOVSize_um);
        for t = 1:numTiles
            scanPaths{t}{zIdx} = tilePaths{t};
            scanMeta{t}{zIdx} = zeros(size(tilePaths{t},1),1);
        end
        fprintf('STL layer %d / %d clipped across %d tiles\n',zIdx,numZ,numTiles);
    end
    obj.MeshEdgeLayers = layers;
    obj.ScanPaths = scanPaths;
    obj.ScanMeta = scanMeta;
    obj.ArbitraryZs = repmat({zLevels},numTiles,1);
    wpValidateMeshPlayback(obj);
end
