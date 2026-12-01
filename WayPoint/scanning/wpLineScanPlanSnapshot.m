function plan=wpLineScanPlanSnapshot(app)
% Value snapshot used to reject resume after geometry, order or recipe edits.
    s=app.hStacks;
    plan=struct('StagePath',app.aPath.Coordinates,'StackStagePath',s.StagePath, ...
        'ScanPaths',{s.ScanPaths},'ScanMeta',{s.ScanMeta},'Z',{s.ArbitraryZs}, ...
        'MaskPosition',app.hMask.Position,'Recipe',struct(),'Work',{{}});
    client=getappdata(app.UIFigure,'WPStageClient');
    plan.StageSession='';plan.StageConfig=struct();
    if ~isempty(client)&&isvalid(client)
        state=client.Latest;
        if isfield(state,'session'),plan.StageSession=state.session;end
        if isfield(state,'config'),plan.StageConfig=state.config;end
    end
    keys={'PixelDwellTime_ms','BeamWaistDiameter_um','Power_pct','Power_mW', ...
        'FramesPerSlice','ZTraversalMode','ZSliceSelection','ZoomFactor','FOVSize_um', ...
        'PockelsCalibration'};
    for k=1:numel(keys)
        if isfield(app.Settings,keys{k}), plan.Recipe.(keys{k})=app.Settings.(keys{k}); end
    end
    assert(isequaln(plan.StagePath,plan.StackStagePath),'WPScan:StagePlanMismatch', ...
        'App and stack stage paths disagree. Replan before scanning.');
    plan.Work=cell(numel(s.ScanPaths),1);
    for t=1:numel(plan.Work)
        n=min(numel(s.ScanPaths{t}),numel(s.ArbitraryZs{t}));
        if numel(s.ScanMeta)>=t && ~isempty(s.ScanMeta{t}), n=min(n,numel(s.ScanMeta{t})); end
        z=round(s.ArbitraryZs{t}(1:n)/.01)*.01; z=z(:);
        ids=getSelectedZSliceIndices(app,z);
        direction='ascend';
        if strcmp(app.Settings.ZTraversalMode,'descending'),direction='descend';end
        [~,order]=sort(z(ids),direction);
        plan.Work{t}=reshape(ids(order),[],1);
    end
end
