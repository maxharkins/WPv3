function testMeshTileClipping()
% Hardware-free regression: redundant overlap, frames, and playback.
    centers=[-600 0;0 0;600 0];
    segs=[-900 0 900 0;-900 10 900 10];
    paths=wpTileMeshRasterSegments(segs,centers,640);
    assert(numel(paths)==3);
    total=0;
    for t=1:3
        chunks=buildPlaybackChunks(paths{t},[],0);
        assert(numel(chunks)==1,'A tile/layer must play as one continuous path');
        assert(all(isfinite(paths{t}(:))),'Per-stroke breaks were inserted');
        for c=1:numel(chunks)
            p=chunks(c).xy;
            assert(all(abs(p(:,1))<=320) && all(abs(p(:,2))<=320));
            assert(~chunks(c).isTravel);
            % Count raster exposure lengths separately from connecting legs.
            total=total+sum(vecnorm(p(2:2:end,:)-p(1:2:end,:),2,2));
        end
    end
    assert(abs(total-3760)<1e-8,'Expected redundant exposure of two 40 um overlaps per raster');
    % Mask translation cancels when converting world centers to local centers.
    offset=[-8631 -17658]; world=centers+offset;
    translated=wpTileMeshRasterSegments(segs,world-offset,640);
    assert(isequaln(paths,translated));
    % Full 2D grid: shared geometry is scanned in BOTH rows and columns.
    grid=[-300 -300;-300 300;300 -300;300 300];
    edge=wpTileMeshRasterSegments([-600 0 600 0],grid,640);
    total=0;
    for t=1:4
        chunks=buildPlaybackChunks(edge{t},[],0);
        for c=1:numel(chunks)
            total=total+sum(vecnorm(diff(chunks(c).xy),2,2));
        end
    end
    assert(abs(total-2480)<1e-8,'Shared XY geometry did not receive redundant exposure');
    % Compare reconstructed world exposure bands at UI overlap 0 and 50.
    for overlap=[0 50]
        spacing=640-overlap;
        pairCenters=[-spacing/2 0;spacing/2 0];
        pair=wpTileMeshRasterSegments([-1000 0 1000 0],pairCenters,640);
        bounds=zeros(2,2);
        for t=1:2
            worldX=pair{t}(:,1)+pairCenters(t,1);
            bounds(t,:)=[min(worldX) max(worldX)];
            assert(abs(diff(bounds(t,:))-640)<1e-8,'A tile lost part of its full FOV');
        end
        shared=min(bounds(:,2))-max(bounds(:,1));
        assert(abs(shared-overlap)<1e-8,'UI overlap did not produce the expected redundant exposure width');
    end
    % Outermost coverage must extend to the full FOV.
    outer=wpTileMeshRasterSegments([-920 0 920 0],centers,640);
    chunks=buildPlaybackChunks(outer{1},[],0);
    assert(min(chunks(1).xy(:,1))==-320);
    single=wpTileMeshRasterSegments([-100 1 100 1], [0 0],640);
    assert(isequal(single{1},[-100 1;100 1]));
    empty=wpTileMeshRasterSegments(zeros(0,4),centers,640);
    assert(all(cellfun(@isempty,empty)));
    % Exercise the actual STL builder with a small closed box and nonzero XY.
    v=[-750 -100 0;750 -100 0;750 100 0;-750 100 0; ...
       -750 -100 20;750 -100 20;750 100 20;-750 100 20];
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5; ...
       2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    app=struct();
    app.Settings=struct('FOVSize_um',640,'BeamWaistDiameter_um',20,'QuantFactorZ_um',10,'MeshStagePlanner','grid','MeshOverlapExposure','once');
    app.hMask=struct('Position',[offset 0],'hTri',struct('BasePoints',v,'ConnectivityList',f));
    stack=Stacks(); stack.isMeshScan=true; stack.StagePath=[world zeros(3,1)];
    stack.MeshEdgeLayers=struct('z',0);
    stack.buildScanPathsFromMeshLayers(app);
    viaMethod=stack.ScanPaths;
    % Direct entry must also repair an existing legacy one-tile stack.
    stack.ScanPaths={{[-750 0;750 0]}};
    wpBuildMeshScanPaths(stack,app);
    assert(isequaln(stack.ScanPaths,viaMethod),'Direct rebuild differs from class-method rebuild');
    assert(numel(stack.ScanPaths)==3 && numel(stack.ScanMeta)==3 && numel(stack.ArbitraryZs)==3);
    assert(isequal(stack.StagePath,[world zeros(3,1)]),'World stage centers changed');
    assert(all(cellfun(@(p)any(~cellfun(@isempty,p)),stack.ScanPaths)),'An occupied tile lost its geometry');
    for t=1:3
        assert(isequal(stack.ArbitraryZs{t},[0;10;20]));
        for z=1:numel(stack.ScanPaths{t})
            p=stack.ScanPaths{t}{z};
            assert(all(isfinite(p(:))),'STL builder inserted stroke breaks');
            if ~isempty(p)
                chunks=buildPlaybackChunks(p,stack.ScanMeta{t}{z},stack.ArbitraryZs{t}(z));
                assert(numel(chunks)==1,'STL tile/layer split into multiple playback calls');
            end
            assert(all(abs(p(:))<=320+1e-8),'STL builder did not produce tile-local coordinates');
        end
    end
    wpValidateMeshPlayback(stack);
    stack.ScanPaths{1}{1}=[0 0;1 0;NaN NaN;2 0;3 0];
    stack.ScanMeta{1}{1}=zeros(5,1);
    try
        wpValidateMeshPlayback(stack);
        error('Test:Expected','Fragmented STL plan was accepted');
    catch ME
        assert(strcmp(ME.identifier,'WPScan:FragmentedMeshPlan'));
    end
    disp('PASS: redundant XY overlap, UI overlap 0 vs 50, local XY, full FOV, one path per tile/layer, stale plan rejection');
end
