function matches=wpScanPlanMatchesSelection(app)
% Cheap UI guard; the full object/configuration snapshot is checked at Start.
    matches=false; plan=app.hScanPlan;
    if ~isstruct(plan) || ~isscalar(plan) || ~isfield(plan,'Execution') || ...
            ~isfield(plan.Execution,'Object') || ~isfield(plan.Execution.Object,'ID')
        return;
    end
    index=selectedSceneObjectIndex(app);
    if isempty(index), return; end
    matches=strcmp(app.hScene.hObjects{index}.ID,plan.Execution.Object.ID);
end
