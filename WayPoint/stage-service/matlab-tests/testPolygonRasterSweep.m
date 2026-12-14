function testPolygonRasterSweep()
% Compare sweep geometry to MATLAB polygon clipping, independent of planner.
    outer=polyshape([0 20 20 0],[0 0 20 20]);
    hole=polyshape([6 14 14 6],[5 5 15 15]);
    notch=polyshape([0 20 20 12 12 8 8 0],[0 0 20 20 7 7 20 20]);
    shapes={outer,subtract(outer,hole),notch, ...
        union(outer,translate(outer,[30 3])), ...
        polyshape([0 10 20 10],[10 0 10 20]),translate(notch,[5964.242 -22511.652])};
    for k=1:numel(shapes)
        for spacing=[.7 4 20]
            actual=sortrows(wpPolygonRasterSegments(shapes{k},spacing),[2 1]);
            expected=sortrows(reference(shapes{k},spacing),[2 1]);
            assert(isequal(size(actual),size(expected)));
            assert(max(abs(actual-expected),[],'all')<1e-7);
        end
        boundary=wpPolygonBoundaryData(shapes{k});
        [x,y]=boundingbox(shapes{k});
        for j=1:30
            line=[x(1)+diff(x)*mod(j*.317,1),y(1)+diff(y)*mod(j*.719,1); ...
                  x(1)+diff(x)*mod(j*.613,1),y(1)+diff(y)*mod(j*.193,1)];
            [~,outside]=intersect(polybuffer(shapes{k},2e-7),line);
            expected=isempty(outside)||~any(vecnorm(diff(outside),2,2)>1e-6);
            assert(wpPolygonContainsSegment(boundary,line)==expected);
        end
    end
    % Shared slicer must return identical raw contours without path sampling.
    v=[0 0 0;10 0 0;0 10 0;0 0 10];f=[1 3 2;1 2 4;2 3 4;3 1 4];
    cfg=struct('zPlanes',[1 3 7],'xySpacing',.1);
    full=sliceTriangulationToScanPaths(triangulation(f,v),cfg);
    cfg.contoursOnly=true;raw=sliceTriangulationToScanPaths(triangulation(f,v),cfg);
    assert(isequal({full.contours},{raw.contours}));assert(all(cellfun(@isempty,{raw.path})));
    % Report representative geometry cost, without a machine-dependent limit.
    angle=(0:199)'*2*pi/200;p=polyshape(100*cos(angle),100*sin(angle));
    started=tic;a=reference(p,.2);oldSeconds=toc(started);
    started=tic;b=wpPolygonRasterSegments(p,.2);newSeconds=toc(started);
    assert(max(abs(sortrows(a,[2 1])-sortrows(b,[2 1])),[],'all')<1e-7);
    fprintf('Raster benchmark: %d rows, clipping %.3fs, sweep %.3fs (%.1fx)\n',size(b,1),oldSeconds,newSeconds,oldSeconds/newSeconds);
    fprintf('PASS: sweep matches polygon clipping; holes, islands, notches, vertex crossings, translated coordinates, safe connectors and raw STL contours\n');
end
function segments=reference(polygon,spacing)
    pieces=regions(polygon);rows={};
    for i=1:numel(pieces)
        [x,y]=boundingbox(pieces(i));n=max(1,ceil(diff(y)/spacing));
        for scanY=y(1)+((1:n)-.5)*(diff(y)/n)
            inside=intersect(pieces(i),[x(1)-1 scanY;x(2)+1 scanY]);
            if size(inside,1)<2,continue;end
            a=inside(1:end-1,:);b=inside(2:end,:);keep=abs(a(:,1)-b(:,1))>1e-8;
            rows{end+1,1}=[a(keep,:) b(keep,:)]; %#ok<AGROW>
        end
    end
    segments=vertcat(zeros(0,4),rows{:});
end
