function testPythonKeplerianStrokes(file)
% Actual user regression: two islands at layer 12 share one continuous waveform.
    if nargin<1
        file='C:\Users\SCIENTIFICA\Box\Zhang&Brown\Scan Objects\STLs\Keplerian_0p5x_V2_100um_base.stl';
    end
    vol=parseSTLFile(file);v=vol.xyz;
    v=v*(300/max(max(v)-min(v)));
    v(:,1:2)=v(:,1:2)-(max(v(:,1:2))+min(v(:,1:2)))/2+[6757.235 -20164.299];
    v(:,3)=v(:,3)-max(v(:,3));
    scene=WPDesignScene;id=scene.addMesh(v,vol.faces,'Keplerian stroke regression');scene.setMeshFill(id,true);
    cfg=struct('ZStep_um',4,'BeamWaist_um',.8,'BeamOverlap',0,'XYResolution_um',2, ...
        'ScanSpeed_mm_s',1000,'Power_pct',0,'FOV_um',1646.291267676838,'Zoom',1,'TileOverlap_um',10);
    plan=wpBuildDesignMeshPlan(scene,id,cfg);tile=plan.Tiles;
    assert(isscalar(tile)&&abs(tile.Z(12)+43.0698523626608)<1e-7);
    [paths,counts]=wpChannelLayerPaths(tile,12,true);
    assert(numel(tile.StrokePaths{12})==2,'Expected two source islands.');
    assert(numel(paths)==1,'Same-field/Z strokes must share one waveform.');
    assert(sum(counts)==size(tile.Segments{12},1));
    % Real sequencer must issue one exposure, blanked only after the layer.
    one=plan;one.Tiles.Z=tile.Z(12);one.Tiles.Segments=tile.Segments(12);
    one.Tiles.StrokePaths=tile.StrokePaths(12);one.Tiles.StrokeEdges=tile.StrokeEdges(12);
    exposures=0;blanked=true;
    ops=struct('blank',@blank,'moveXY',@(~)[],'moveZ',@(~)[],'assertXY',@(~)[],'expose',@expose);
    result=wpExecuteChannelPlan(one,ops,@()false,@(~)[]);
    assert(exposures==1&&result.completedStrokes==1&&blanked);
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    sections=sliceTriangulationToScanPaths(triangulation(vol.faces,v), ...
        struct('zPlanes',tile.Z(12),'contoursOnly',true));
    fig=figure('Visible','off','Color','w','Position',[100 100 1100 580]);guard=onCleanup(@()delete(fig)); %#ok<NASGU>
    hold on;
    for k=1:numel(sections.contours)
        boundary=sections.contours{k}-tile.XY;plot(boundary(:,1),boundary(:,2),'-','Color',[.65 .65 .65]);
    end
    colors=lines(numel(paths));
    for k=1:numel(paths)
        plot(paths{k}(:,1),paths{k}(:,2),'-','Color',colors(k,:),'LineWidth',1);
        plot(paths{k}(1,1),paths{k}(1,2),'go','MarkerFaceColor','g');
        plot(paths{k}(end,1),paths{k}(end,2),'rx','LineWidth',1.5);
    end
    axis equal;grid on;xlabel('Tile-local X (um)');ylabel('Tile-local Y (um)');
    allPoints=vertcat(paths{:});
    xlim([min(allPoints(:,1))-10 max(allPoints(:,1))+10]);
    ylim([min(allPoints(:,2))-10 max(allPoints(:,2))+10]);
    title('Keplerian | Z = -43.070 um | 1 continuous waveform | XY = 2 um');
    exportgraphics(fig,fullfile(root,'build','keplerian-two-strokes.png'),'Resolution',150);
    fprintf('PASS: actual Keplerian layer has 1 waveform across 2 islands; all rows retained; blanked after layer\n');
    function blank(),blanked=true;end
    function expose(~)
        assert(blanked);exposures=exposures+1;blanked=false;
    end
end
