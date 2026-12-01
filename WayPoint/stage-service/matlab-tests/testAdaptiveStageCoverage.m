function testAdaptiveStageCoverage()
% Offline only: no instrument handles, motor clients, DAQ or laser calls.
    shapes={rect([0 0],[80 60]),rect([0 0],[900 650]), ...
        polyshape([0 900 910 10],[0 900 890 -10]), ...
        union(rect([0 0],[900 50]),rect([400 -400],[450 450])), ...
        union(rect([0 0],[20 20]),rect([1100 900],[1120 920])), ...
        subtract(rect([0 0],[900 900]),rect([30 30],[870 870])), ...
        rect([0 0],[.001 1100])};
    for k=1:numel(shapes)
        for overlap=[0 30]
            p=shapes{k}; start=[-100 -200];
            tic; [c,s]=wpPlanAdaptiveStageCoverage(p,[300 220],overlap,start); elapsed=toc;
            assertCovered(p,c,[300 220]-overlap);
            assert(s.tileCount<=s.baselineTileCount);
            assert(s.routeLength_um<=s.initialRouteLength_um+1e-8);
            [again,~]=wpPlanAdaptiveStageCoverage(p,[300 220],overlap,start);
            assert(isequal(c,again),'Planner must be deterministic');
            delta=[-8382 -18648];
            shifted=wpPlanAdaptiveStageCoverage(translate(p,delta),[300 220],overlap,start+delta);
            assertCovered(translate(p,delta),shifted,[300 220]-overlap);
            fprintf('Coverage shape %d overlap %g: %d fields, %.3f s\n',k,overlap,size(c,1),elapsed);
        end
    end
    % Empty geometry and invalid overlap fail predictably.
    c=wpPlanAdaptiveStageCoverage(polyshape(),300,0); assert(isempty(c));
    try
        wpPlanAdaptiveStageCoverage(shapes{1},300,300);
        error('Test:Expected','Invalid overlap was accepted');
    catch ME
        assert(strcmp(ME.identifier,'WPScan:TileOverlap'));
    end
    % The adaptive clipper accepts sparse arbitrary fields, legacy stays strict.
    centers=[0 0;400 350;900 -100];
    paths=wpTileMeshRasterSegments([-100 0 100 0;800 -100 1000 -100],centers,300,'adaptive');
    assert(isempty(paths{2}) && ~isempty(paths{1}) && ~isempty(paths{3}));
    % Shared raster strokes are exposed once, even with heavy irregular overlap.
    segs=[-300 0 500 0;-250 60 500 60];
    cc=[-150 0;50 50;250 -20;450 70];
    pp=wpTileMeshRasterSegments(segs,cc,[400 300],'adaptive');
    intervals=zeros(0,4);
    for t=1:numel(pp)
        q=pp{t}+cc(t,:);
        for j=1:2:size(q,1)
            intervals(end+1,:)=[min(q(j:j+1,1)) q(j,2) max(q(j:j+1,1)) q(j+1,2)]; %#ok<AGROW>
        end
    end
    assert(abs(sum(intervals(:,3)-intervals(:,1))-1550)<1e-8,'Duplicate or missing raster exposure');
    for i=1:size(intervals,1)
        for j=i+1:size(intervals,1)
            if abs(intervals(i,2)-intervals(j,2))<1e-9
                assert(min(intervals(i,3),intervals(j,3))-max(intervals(i,1),intervals(j,1))<=1e-9);
            end
        end
    end
    try
        wpTileMeshRasterSegments([0 0 10 0],centers,300);
        error('Test:Expected','Legacy grid check was removed');
    catch ME
        assert(strcmp(ME.identifier,'WPScan:MeshTileGrid'));
    end
    % Real STL builder: translated multi-Z mesh and UI/stack synchronization.
    v=[0 0 0;900 0 0;900 60 0;0 60 0;0 0 20;900 0 20;900 60 20;0 60 20];
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    app=AdaptiveStageTestApp();
    app.Settings=struct('FOVSize_um',300,'BeamWaistDiameter_um',20,'QuantFactorZ_um',10);
    app.hMask=struct('Position',[-8382 -18648 0],'hTri',struct('BasePoints',v,'ConnectivityList',f));
    app.hStage=struct('Position',[-8400 -18600 0]);
    app.Tile_Overlap_Edit_Field=struct('Value',30);
    app.aPath=Path(); app.aPath.Coordinates=[0 0 0];
    stack=Stacks(); stack.isMeshScan=true; stack.MeshEdgeLayers=struct('z',0); stack.StagePath=[0 0 0];
    wpBuildMeshScanPaths(stack,app);
    assert(isequal(stack.StagePath,app.aPath.Coordinates));
    assert(size(stack.StagePath,1)==numel(stack.ScanPaths));
    local=stack.StagePath(:,1:2)-app.hMask.Position(1:2);
    assertCovered(rect([0 0],[900 60]),local,[270 270]);
    for t=1:numel(stack.ScanPaths)
        assert(isequal(stack.ArbitraryZs{t},[0;10;20]));
        for z=1:numel(stack.ScanPaths{t})
            p=stack.ScanPaths{t}{z};
            assert(all(abs(p(:))<=150+1e-8));
            chunks=buildPlaybackChunks(p,stack.ScanMeta{t}{z},stack.ArbitraryZs{t}(z));
            assert(isempty(p) || (numel(chunks)==1 && ~chunks.isTravel));
        end
    end
    wpValidateMeshPlayback(stack);
    % Imaging planner results remain rectangular, independent of ablation.
    plan=wpBuildDesignMosaicPlan([-500 -300 500 300],[12 12],2,.1,7,5);
    m=wpBuildChannelMosaic(plan,2,.1,false,5);
    assert(size(unique(m.XY,'rows'),1)==numel(unique(m.XY(:,1)))*numel(unique(m.XY(:,2))));
    assert(all(cellfun(@(z)isequal(z,12),m.Z)));
    fprintf('PASS: adaptive coverage, sparse clipping, STL integration, mosaics unchanged\n');
end

function p=rect(a,b)
    p=polyshape([a(1) b(1) b(1) a(1)],[a(2) a(2) b(2) b(2)]);
end

function assertCovered(region,centers,fov)
    covered=polyshape();
    for k=1:size(centers,1)
        covered=union(covered,rect(centers(k,:)-fov/2,centers(k,:)+fov/2));
    end
    assert(area(subtract(region,covered))<=max(1e-9,area(region)*1e-11),'Uncovered geometry');
end
