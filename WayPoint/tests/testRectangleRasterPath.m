function testRectangleRasterPath()
    root=fileparts(fileparts(mfilename('fullpath')));addpath(fullfile(root,'planning'));
    % Four passes in a one-micron pixel row, with vertical endpoint turns.
    [p,info]=getRectangleRasterPath([0 .5 10 1],.25);
    expected=[-5 .125;5 .125;5 .375;-5 .375;-5 .625;5 .625;5 .875;-5 .875];
    assert(isequal(p,expected) && info.RowCounts==4);
    assert(all(info.LaserOn) && numel(info.LaserOn)==size(p,1)-1);
    assert(isequal(size(info.ConnectorSegmentIndices),[0 1]));
    assert(isempty(info.ConnectorLengths_um) && info.JumpThreshold_um==5);
    % Tall merged run: same pitch, no rasterization into individual pixels.
    [p,info]=getRectangleRasterPath([3 2 6 4],.25);
    assert(info.RowCounts==16 && size(p,1)==32);
    assert(all(abs(diff(p(1:2:end,2))-.25)<1e-12));
    assert(all(p(:,1)==0 | p(:,1)==6));
    % Half-open shared lattice never repeats the shared horizontal boundary.
    [p,info]=getRectangleRasterPath([0 .5 4 1;0 1.5 4 1],.5);
    assert(isequal(info.RowCounts,[2;2]));
    assert(isequal(sort(unique(p(:,2))),[.25;.75;1.25;1.75]));
    assert(all(info.LaserOn));
    % Preserve rectangle order and choose the closest entry corner.
    [p,info]=getRectangleRasterPath([0 .5 4 1;10 .5 4 1],.5,[2 .75]);
    assert(isequal(p(1,:),[2 .75]));
    ranges=info.VertexRanges;
    previous=p(ranges(1,2),:);second=p(ranges(2,1),:);
    candidates=[8 .25;12 .25;8 .75;12 .75];
    assert(norm(second-previous)==min(vecnorm(candidates-previous,2,2)));
    assert(size(p,1)==8 && all(info.LaserOn));
    assert(isequal(info.ConnectorSegmentIndices,ranges(1,2)));
    assert(info.ConnectorLengths_um==norm(second-previous));
    % Connector lengths exclude hatch lines and the optional initial approach.
    [q,custom]=getRectangleRasterPath([0 .5 4 1;10 .5 4 1],.5,[2 .75], ...
        JumpThreshold_um=0);
    assert(isequal(q,p) && custom.JumpThreshold_um==0);
    assert(isequal(custom.ConnectorLengths_um,info.ConnectorLengths_um));
    [~,blanked]=getRectangleRasterPath([0 .5 4 1;10 .5 4 1],.5,[2 .75], ...
        JumpThreshold_um=info.ConnectorLengths_um,BlankBeamInLargeJumps=true);
    assert(all(blanked.LaserOn)); % equality is not a large jump
    [~,blanked]=getRectangleRasterPath([0 .5 4 1;10 .5 4 1],.5,[2 .75], ...
        JumpThreshold_um=0,BlankBeamInLargeJumps=true);
    assert(isequal(find(~blanked.LaserOn),info.ConnectorSegmentIndices));
    % A thin clipped fragment with no grid line still receives one scan pass.
    [p,info]=getRectangleRasterPath([0 .01 2 .01],1);
    assert(isequal(p,[-1 .01;1 .01]) && info.MidpointFallback);
    % Different FOV coordinate frames retain the same world-space hatch phase.
    world=[12 8 4 3];center=[10 7];local=world;local(1:2)=local(1:2)-center;
    a=getRectangleRasterPath(world,.4,[],HatchOriginY=-2);
    b=getRectangleRasterPath(local,.4,[],HatchOriginY=-2-center(2));
    assert(max(abs(a-(b+center)),[],'all')<1e-12);
    [empty,info]=getRectangleRasterPath(zeros(0,4),.5);
    assert(isequal(size(empty),[0 2]));
    assert(isequal(size(info.ConnectorSegmentIndices),[0 1]));
    assert(isequal(size(info.ConnectorLengths_um),[0 1]));
    for r={[0 0 0 1],[0 0 1 -1],[0 NaN 1 1]}
        failed=false;try,getRectangleRasterPath(r{1},.25);catch,failed=true;end
        assert(failed);
    end
    disp('PASS: cornered rasters, exact pitch, endpoint turns, laser-on connectors, entry selection, thin fragments and shared hatch lattice');
end
