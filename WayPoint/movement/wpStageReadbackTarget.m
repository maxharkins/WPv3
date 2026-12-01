function target=wpStageReadbackTarget(xy,state)
% Match the service's MOVE serialization and hardware-resolution rounding.
% Keep the fractional plan/galvo origins unchanged; this is a readback target.
    validateattributes(xy,{'numeric'},{'real','finite','numel',2});
    target=double(xy(:));
    if ~isfield(state,'config') || ~isfield(state.config,'resolution_um')
        return; % Compatibility with value snapshots from older clients/tests.
    end
    resolution=state.config.resolution_um;
    validateattributes(resolution,{'numeric'},{'real','finite','scalar','positive','<=',100});
    % WPStageClient sends %.12g coordinates; round the same transmitted value.
    for k=1:2, target(k)=str2double(sprintf('%.12g',target(k))); end
    target=round(target/resolution)*resolution;
end
