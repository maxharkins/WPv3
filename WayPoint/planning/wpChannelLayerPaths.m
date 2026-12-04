function [paths,counts]=wpChannelLayerPaths(tile,layer,contour)
% Use the same stroke ordering for waveform preparation and playback.
    segments=tile.Segments{layer};
    if ~contour
        paths={wpChannelRasterPath(segments)};
        counts=size(segments,1);
    elseif isfield(tile,'StrokePaths')
        paths=tile.StrokePaths{layer};
        counts=tile.StrokeEdges{layer};
    else
        paths=arrayfun(@(i)[segments(i,1:2);segments(i,3:4)],1:size(segments,1),'UniformOutput',false);
        counts=ones(1,numel(paths));
    end
end
