function testMeshStageIntervals()
% No polyshape repair or union is allowed in STL stage planning, including
% hundreds of repeated slices. Verify coverage independently via intervals.
    old=warning('error','MATLAB:polyshape:repairedBySimplify');
    guard=onCleanup(@()warning(old));
    input=[-700 0 700 0;-700 .001 700 .001;0 450 .001 450;1200 -300 1240 -300];
    for overlap=[0 30]
        for shift={[0 0],[-8382 -18648]}
            delta=shift{1}; s=input+[delta delta];
            [c,stats]=wpPlanMeshStageCoverage(s,[300 220],overlap,delta);
            verify(s,c,[300 220]-overlap);
            assert(stats.uncoveredLength_um==0);
            assert(stats.tileCount<=stats.baselineTileCount);
            assert(stats.routeLength_um<=stats.initialRouteLength_um+1e-8);
            [again,repeated]=wpPlanMeshStageCoverage(repmat(s,250,1),[300 220],overlap,delta);
            assert(isequal(c,again),'Identical slices changed coverage');
            assert(repeated.uniqueStrokeCount==size(input,1));
        end
    end
    % Both endpoints fit in distant fields, but the middle must also fit.
    s=[0 0 1000 0]; c=wpPlanMeshStageCoverage(s,100,0);
    assert(size(c,1)>=10); verify(s,c,[100 100]);
    assert(isempty(wpPlanMeshStageCoverage(zeros(0,4),100,0)));
    try
        wpPlanMeshStageCoverage([0 0 1 1],100,0); error('Test:Expected','Diagonal accepted');
    catch err
        assert(strcmp(err.identifier,'WPScan:MeshRasterSegments'));
    end
    % Exercise the complete builder with repeated dense contours. The old
    % polygon-union implementation warns on these coplanar STL boundaries.
    app=AdaptiveStageTestApp();
    v=[0 0 0;900 0 0;900 60 0;0 60 0;0 0 20;900 0 20;900 60 20;0 60 20];
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    app.Settings=struct('FOVSize_um',300,'BeamWaistDiameter_um',4,'QuantFactorZ_um',1);
    app.hMask=struct('Position',[0 0 0],'hTri',struct('BasePoints',v,'ConnectivityList',f));
    app.hStage=struct('Position',[0 0 0]); app.Tile_Overlap_Edit_Field=struct('Value',0);
    app.aPath=Path(); app.aPath.Coordinates=[0 0 0];
    stack=Stacks(); stack.isMeshScan=true; stack.StagePath=[0 0 0];
    wpBuildMeshScanPaths(stack,app);
    assert(numel(stack.MeshEdgeLayers)==21,'Z spacing changed');
    for z=1:numel(stack.MeshEdgeLayers)
        segs=contoursToScanSegments(stack.MeshEdgeLayers(z).contours,2);
        verify(segs,stack.StagePath(:,1:2),[300 300]);
    end
    assert(isequal(stack.StagePath,app.aPath.Coordinates));
    app.Settings.BeamWaistDiameter_um=-1;
    failed=false;
    try, wpBuildMeshScanPaths(stack,app); catch, failed=true; end
    assert(failed && isempty(stack.ScanPaths) && isempty(stack.ScanMeta) && isempty(stack.ArbitraryZs), ...
        'An aborted rebuild retained executable paths from an older stage plan');
    fprintf('PASS: exact stroke coverage, repeated slices, multi-Z builder, no polygon repair\n');
end

function verify(segs,centers,fov)
    for k=1:size(segs,1)
        y=segs(k,2); x=[segs(k,1) segs(k,3)];
        fields=centers(abs(centers(:,2)-y)<=fov(2)/2,:);
        bands=sortrows([fields(:,1)-fov(1)/2 fields(:,1)+fov(1)/2],1);
        reach=x(1);
        for b=1:size(bands,1)
            if bands(b,1)<=reach+1e-9, reach=max(reach,bands(b,2)); end
        end
        assert(reach>=x(2)-1e-9,'A stroke interior was missed');
    end
end
