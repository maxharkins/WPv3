function [paths,counts,segments,pathKeys,edgeSpeeds,edgeExposure]=wpChannelLayerPaths(tile,layer,contour)
% Use the same stroke ordering for waveform preparation and playback.
    pathKeys={};edgeSpeeds={};edgeExposure={};
    if isfield(tile,'StrokeSpeeds')&&~isempty(tile.StrokeSpeeds),edgeSpeeds=tile.StrokeSpeeds{layer};end
    if isfield(tile,'StrokeExposureEdges')&&~isempty(tile.StrokeExposureEdges)
        edgeExposure=tile.StrokeExposureEdges{layer};
    end
    if isfield(tile,'LayerFiles')&&~isempty(tile.LayerFiles)
        data=wpReadScanLayer(tile,layer);
        paths=data.paths;counts=data.counts;segments=data.segments;
        if isfield(data,'pathKeys'),pathKeys=data.pathKeys;end
    else
        segments=tile.Segments{layer};
        if ~contour
            paths={wpChannelRasterPath(segments)};
            counts=size(segments,1);
        elseif isfield(tile,'StrokePaths')&&~isempty(tile.StrokePaths)
            paths=tile.StrokePaths{layer};
            counts=tile.StrokeEdges{layer};
        else
            paths=arrayfun(@(i)[segments(i,1:2);segments(i,3:4)],1:size(segments,1),'UniformOutput',false);
            counts=ones(1,numel(paths));
        end
    end
    rasterRows=isfield(tile,'ContinuousRasterRows')&&isequal(tile.ContinuousRasterRows,true);
    if (~contour||rasterRows)&&(~isfield(tile,'LayerFiles')||isempty(tile.LayerFiles))
        raster=wpChannelRasterPath(segments);
        paths=arrayfun(@(k)raster(k:k+1,:),1:2:size(raster,1),'UniformOutput',false);
        counts=ones(1,numel(paths));
    end
    % Reject whole source strokes, not individual edges of a valid curve.
    keep=cellfun(@(p)sum(vecnorm(diff(p),2,2))>=.2,paths);
    if any(~keep)
        segmentKeep=repelem(keep(:),counts(:));
        segments=segments(segmentKeep,:);
        paths=paths(keep);counts=counts(keep);
        if ~isempty(pathKeys),pathKeys=pathKeys(keep);end
        if ~isempty(edgeSpeeds),edgeSpeeds=edgeSpeeds(keep);end
        if ~isempty(edgeExposure),edgeExposure=edgeExposure(keep);end
    end
    if isempty(paths),return;end
    if isfield(tile,'ContinuousScanSpeed_mm_s')&&~isempty(tile.ContinuousScanSpeed_mm_s)
        speed=tile.ContinuousScanSpeed_mm_s;
        if isempty(edgeSpeeds)
            % Raster plans without explicit strokes still have travel edges.
            [path,speeds,exposure]=wpContinuousStroke(paths,speed,1000);
            paths={path};edgeSpeeds={speeds};edgeExposure={exposure};counts=sum(counts);pathKeys={};
        elseif numel(paths)>1
            error('WPScan:ContinuousSpeeds','Multiple pre-timed strokes must be rebuilt before continuous playback.');
        end
    end
end
