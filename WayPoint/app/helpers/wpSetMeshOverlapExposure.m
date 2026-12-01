function wpSetMeshOverlapExposure(app,policy)
% Session setting for STL ablation. Changing it requires replanning.
    policy=char(policy);
    if ~any(strcmp(policy,{'once','configured'}))
        error('WPScan:MeshExposurePolicy','Choose once or configured.');
    end
    old='configured';
    if isfield(app.Settings,'MeshOverlapExposure'), old=app.Settings.MeshOverlapExposure; end
    app.Settings.MeshOverlapExposure=policy;
    if strcmp(old,policy), return; end
    if isprop(app,'hStacks') && ~isempty(app.hStacks) && isvalid(app.hStacks) && app.hStacks.isMeshScan
        app.hStacks.ScanPaths={}; app.hStacks.ScanMeta={};
    end
end
