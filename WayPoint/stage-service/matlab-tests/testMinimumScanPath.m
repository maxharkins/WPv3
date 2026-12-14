function testMinimumScanPath()
% Current source strokes are filtered before fast connecting edges are added.
    paths={[0 0;.00053944 0],[10 0;10.199 0],[0 0;.2 0], ...
        [20 0;20.05 .05;20.1 0;20.15 .05]};
    pieces=cellfun(@(p)[p(1,:) p(end,:)],paths,'UniformOutput',false);
    segments=vertcat(pieces{:});
    tile=struct('Z',0,'XY',[0 0],'Segments',{{segments}}, ...
        'StrokePaths',{{paths}},'StrokeEdges',{{ones(1,4)}}, ...
        'ContinuousScanSpeed_mm_s',80);
    [p,c,s,~,v]=wpChannelLayerPaths(tile,1,true);
    assert(numel(p)==1&&c==2&&size(s,1)==2);
    assert(isequal(s,segments(3:4,:))&&any(v{1}==1000));
    assert(isequal(p{1}(1:2,:),paths{3}));
    tile.StrokePaths={{paths{1},paths{2}}};tile.StrokeEdges={[1 1]};tile.Segments={segments(1:2,:)};
    [p,c,s,~,v]=wpChannelLayerPaths(tile,1,true);
    assert(isempty(p)&&isempty(c)&&isempty(s)&&isempty(v));
    % Reproduce the former 296.6 MHz artifact without raising the clock.
    [xy,fs,duration]=wpSampleVariableSpeedPath([0 0;.00053944 0],80,.6);
    assert(size(xy,1)==2&&abs(fs-80000/.6)<1e-9);
    assert(abs(duration-2/fs)<1e-12&&all(isfinite(xy),'all'));
    [~,fs,duration]=wpSampleVariableSpeedPath([0 0;.2 0],80,.6);
    assert(abs(fs-80000/.6)<1e-9&&abs(duration-2/fs)<1e-12);
    fprintf('PASS 0.2 um cutoff, retained curve edges, empty layers and bounded short-path clock\n');
end
