function testMeshPlanningPerformance()
% Structural regressions for large contour graphs and dense tile fill.
% No timing thresholds: verify all geometry survives the fast algorithms.
    edges=[0 0 10000 0;10000 0 10000 10000;10000 10000 0 10000;0 10000 0 0];
    c=wpStitchSliceSegments(edges,1e-6,1e-5,false);
    assert(numel(c)==1 && isequal(c{1},[edges(:,1:2);0 0]), ...
        'Large geometry overflowed the contour adjacency index');
    c=wpStitchSliceSegments([0 0 1 0;1 0 2 0],1e-6,1e-5,true);
    assert(isequal(c{1},[0 0;1 0;2 0]));
    assert(isempty(wpStitchSliceSegments([0 0 1 0],1e-6,1e-5,false)));
    assert(isempty(wpStitchSliceSegments(zeros(0,4),1e-6,1e-5,false)));
    % Two separated islands must remain separate, with their edge order intact.
    c=wpStitchSliceSegments([edges;edges+20000],1e-6,1e-5,false);
    assert(numel(c)==2 && isequal(c{2},c{1}+20000));
    % Raster intersections preserve the original half-open vertex convention,
    % including horizontal edges and lines exactly through polygon vertices.
    polygons={[0 0;10 0;10 10;0 10;0 0], ...
        [0 0;10 5;0 10;3 5;0 0],[0 0;1 1],zeros(0,2)};
    for k=1:numel(polygons)
        poly=polygons{k};
        for y=[-1 0 .5 1 5 9.9 10 11]
            expected=[];
            for j=1:size(poly,1)-1
                a=poly(j,:); b=poly(j+1,:);
                if (a(2)<=y && b(2)>y) || (b(2)<=y && a(2)>y)
                    t=(y-a(2))/(b(2)-a(2));
                    expected(end+1)=a(1)+t*(b(1)-a(1)); %#ok<AGROW>
                end
            end
            assert(isequal(intersectHorizontalLine(poly,y),expected));
        end
    end
    % Dense filled rows, repeated at multiple disconnected X intervals.
    y=linspace(-300,300,10000).';
    segs=[repmat(-300,numel(y),1) y repmat(-20,numel(y),1) y; ...
        repmat(20,numel(y),1) y repmat(300,numel(y),1) y];
    p=wpTileMeshRasterSegments(segs,[0 0],640,'adaptive','once',0);
    assert(size(p{1},1)==2*size(segs,1));
    q=p{1}; a=q(1:2:end,:); b=q(2:2:end,:);
    actual=[min(a(:,1),b(:,1)),a(:,2),max(a(:,1),b(:,1)),b(:,2)];
    assert(isequal(sortrows(actual),sortrows(segs)),'Fast stroke ordering lost or duplicated fill');
    assert(all(isfinite(q(:))));
    chunks=buildPlaybackChunks(q,[],0);
    assert(numel(chunks)==1 && ~chunks.isTravel);
    % Same geometry and input order give exactly the same continuous path.
    again=wpTileMeshRasterSegments(segs,[0 0],640,'adaptive','once',0);
    assert(isequal(p,again));
    fprintf('PASS: linear contour walks, large XY extents, 20000 fill strokes preserved\n');
end
