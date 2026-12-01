function wpValidateMeshPlayback(stack)
% Reject stale segmented STL plans before issuing any hardware commands.
    if ~stack.isMeshScan, return; end
    for t=1:numel(stack.ScanPaths)
        for z=1:numel(stack.ScanPaths{t})
            p=stack.ScanPaths{t}{z};
            if isempty(p), continue; end
            meta=[];
            if numel(stack.ScanMeta)>=t && numel(stack.ScanMeta{t})>=z
                meta=stack.ScanMeta{t}{z};
            end
            zBase=stack.ArbitraryZs{t}(z);
            chunks=buildPlaybackChunks(p,meta,zBase);
            if numel(chunks)~=1 || chunks(1).isTravel || any(~isfinite(p(:)))
                error('WPScan:FragmentedMeshPlan', ...
                    ['STL plan rejected before scanning: tile %d, Z layer %d contains %d playback chunks. ' ...
                     'Expected one continuous XY scan path per occupied tile/layer. ' ...
                     'Stored scan coordinates still contain breaks or travel flags from an older plan. ' ...
                     'Clear wpTileMeshRasterSegments and wpBuildMeshScanPaths, then rebuild using ' ...
                     'wpBuildMeshScanPaths(hWP.hStacks,hWP). Do not start until validation passes.'], ...
                    t,z,numel(chunks));
            end
        end
    end
end
