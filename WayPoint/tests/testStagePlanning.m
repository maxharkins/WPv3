function testStagePlanning()
% Hardware-free coverage, seams, all four scan types, native coordinates.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'planning'),fullfile(root,'geometry','slicing'));
    c=[0 0;40 40];r=[-50 -50 50 50;-10 -10 90 90];
    zero=getTileRectangles(r,c,100,0);
    positive=getTileRectangles(r,c,100,20);
    assert(abs(totalArea(zero)-16400)<1e-8);
    assert(abs(totalArea(positive)-18400)<1e-8); % L seam: 2*60*20-20*20
    assert(abs(repeatedArea(zero,c))<1e-8);
    assert(abs(repeatedArea(positive,c)-2000)<1e-8);
    % Expanded pieces within one field must never duplicate area.
    for t=1:2,assertNoInternalOverlap(positive{t});end
    % Incidental overlap is 80 um; requested seam remains 20 um.
    p=getTileRectangles([-40 -5 60 5],[0 0;20 0],100,20);
    assert(abs(repeatedArea(p,[0 0;20 0])-200)<1e-8);
    sparse=[0 0 10 10;400 400 410 410];
    [centers,info]=getStageCoverage(sparse,100,20,'adaptive',[-20 -20]);
    assert(size(centers,1)==2&&info.UncoveredArea_um2==0);
    getTileRectangles(sparse,centers,100,20);
    a=getScanPlan([0 0 180 20],100,20,'extrusion',[0 5 10]);
    assert(all(arrayfun(@(t)isequal(t.Z,[0 5 10]),a.Tiles)));
    layers=struct('Z',{0,5,10},'Rectangles',{[0 0 10 10],zeros(0,4),[400 400 410 410]});
    v=getScanPlan(layers,100,20,'volume');
    assert(numel(v.Tiles)==2);
    assert(isequal(sort([v.Tiles.Z]),[0 10]));
    assert(all(arrayfun(@(t)numel(t.Z)==1,v.Tiles)));
    m=getScanPlan(sparse,100,20,'mosaic',7);
    s=getScanPlan(sparse,100,20,'mosaic-stack',[7 9]);
    assert(isequal(vertcat(m.Tiles.XY),vertcat(s.Tiles.XY)));
    assert(all(arrayfun(@(t)isequal(t.Z,[7 9]),s.Tiles)));
    xy=vertcat(s.Tiles.XY);assert(all(abs(diff(unique(xy(:,1)))-80)<1e-8));
    assert(all(abs(diff(unique(xy(:,2)))-80)<1e-8));
    [ordered,indices]=getStageOrder([50 50;0 0;20 0],[0 0]);
    original=[50 50;0 0;20 0];assert(isequal(ordered,original(indices,:)));
    % Native rectangles are cell edges, with nonzero origin and physical Z.
    file=[tempname '.wpr'];guard=onCleanup(@()delete(file)); %#ok<NASGU>
    fid=fopen(file,'w','ieee-le');fwrite(fid,'WPSRECT1','char');
    fwrite(fid,[1 0],'uint32');fwrite(fid,[4 4 1],'uint64');
    fwrite(fid,[100 -200 30 2 3],'double');
    fwrite(fid,[0 1],'uint64');fwrite(fid,[1 2 2 1],'uint64');fclose(fid);
    n=getScanPlan(struct('FilePath',file),100,0,'volume');
    assert(n.Tiles.Z==31.5);
    physical=n.Tiles.Rectangles{1}+[n.Tiles.XY n.Tiles.XY];
    assert(isequal(physical,[102 -196 106 -194]));
    empty=getScanPlan(struct('Z',0,'Rectangles',zeros(0,4)),100,0,'volume');
    assert(isempty(empty.Tiles));
    try,getStageCoverage(sparse,100,100);error('Test:Expected','Invalid overlap accepted');
    catch err,assert(~strcmp(err.identifier,'Test:Expected'));end
    % Independent polygon-area verification on translated, overlapping inputs.
    rng(17);
    for trial=1:8
        lo=rand(5,2)*160+[-700 1200];
        rectangles=[lo lo+5+rand(5,2)*45];
        region=asPolygon(rectangles);
        for overlap=[0 15]
            centers=getStageCoverage(rectangles,90,overlap,'adaptive',[-700 1200]);
            pieces=getTileRectangles(rectangles,centers,90,overlap);
            covered=polyshape();sumArea=0;
            for t=1:numel(pieces)
                assertNoInternalOverlap(pieces{t});
                world=pieces{t}+[centers(t,:) centers(t,:)];
                part=asPolygon(world);covered=union(covered,part);sumArea=sumArea+area(part);
                assert(all(abs(pieces{t}(:))<=45+1e-8));
            end
            assert(area(subtract(region,covered))<1e-7);
            assert(area(subtract(covered,region))<1e-7);
            if overlap==0,assert(abs(sumArea-area(region))<1e-7);end
        end
    end
    fprintf('PASS: stage coverage, diagonal seams, extrusion, volume Z occupancy, mosaics, native rectangle coordinates\n');
end
function a=totalArea(tiles)
    a=0;for t=1:numel(tiles),r=tiles{t};a=a+sum(prod(r(:,3:4)-r(:,1:2),2));end
end
function a=repeatedArea(tiles,c)
    a=0;x=tiles{1}+[c(1,:) c(1,:)];y=tiles{2}+[c(2,:) c(2,:)];
    for i=1:size(x,1)
        for j=1:size(y,1)
            a=a+prod(max(0,min(x(i,3:4),y(j,3:4))-max(x(i,1:2),y(j,1:2))));
        end
    end
end
function assertNoInternalOverlap(r)
    for i=1:size(r,1)
        for j=i+1:size(r,1)
            assert(any(min(r(i,3:4),r(j,3:4))<=max(r(i,1:2),r(j,1:2))));
        end
    end
end

function p=asPolygon(rectangles)
    p=polyshape();
    for k=1:size(rectangles,1)
        r=rectangles(k,:);
        p=union(p,polyshape(r([1 3 3 1]),r([2 2 4 4])));
    end
end
