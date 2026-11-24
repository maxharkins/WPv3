function groups=wpMosaicVolumeGroups(mosaic)
% Exactly one native GRAB: all XY volumes must share a fixed Z series.
    reference=mosaic.Z{1};
    same=cellfun(@(z)numel(z)==numel(reference)&&all(abs(z(:)-reference(:))<1e-8),mosaic.Z);
    if ~all(same)
        error('WPImaging:ZSeries','Mosaic requires one shared Z series for a single multi-volume GRAB. Rebuild the plan.');
    end
    groups={1:size(mosaic.XY,1)};
end
