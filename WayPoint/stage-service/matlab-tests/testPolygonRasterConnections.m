function testPolygonRasterConnections()
% Geometry only. No microscope or stage connections.
    cfg=struct('ZStep_um',2,'BeamWaist_um',.8,'BeamOverlap',0, ...
        'FOV_um',630.852,'Dwell_s',.00065,'Power_pct',10,'Zoom',1.3);
    % A concave polygon forces turn validation, including its slanted sides.
    vertices=[0 0;120 0;100 100;70 100;70 60;50 60;50 100;20 100];
    counts=[];
    for offset=[0 5964.242 -14770]
        scene=WPDesignScene;
        scene.addPolygon(vertices+[offset -22511.652],[115 115],'Notched polygon');
        scene.setPolygonFill(1,true);
        plan=wpBuildDesignContourPlan(scene,1,cfg);
        assert(numel(plan.Tiles)==1);
        tile=plan.Tiles;paths=tile.StrokePaths{1};
        counts(end+1)=numel(paths); %#ok<AGROW>
        % There must be a continuous raster across the full unnotched base.
        lengths=cellfun(@(p)size(p,1),paths);
        assert(max(lengths)>100,'Boundary turns unnecessarily fragmented the raster');
        local=translate(scene.Objects{1}.Polygon,-tile.XY);
        region=polybuffer(local,2e-7);
        for k=1:numel(paths)
            [~,outside]=intersect(region,paths{k});
            assert(~any(vecnorm(diff(outside),2,2)>1e-7),'A connected stroke crosses the notch');
        end
        assert(numel(paths)==2,'A single notch should produce two continuous branches, not fragmented rows');
    end
    assert(all(counts==counts(1)),'Stage coordinates changed raster connectivity');
    % Bottom-facing notch like the instrument screenshot: retain two long
    % branches even when their outer and inner edges are both slanted.
    vertices=[-200 -100;-120 -100;-112 43;-70 0;100 -100;180 -100;180 -20;-105 135;-187 117];
    scene=WPDesignScene;
    scene.addPolygon(vertices+[5964.242 -22511.652],[115 115],'Slanted bottom notch');
    scene.setPolygonFill(1,true);
    plan=wpBuildDesignContourPlan(scene,1,cfg);
    assert(numel(plan.Tiles)==1&&plan.Strokes==2,'Slanted notch fragmented into individual rows');
    tile=plan.Tiles;local=translate(scene.Objects{1}.Polygon,-tile.XY);
    region=polybuffer(local,2e-7);
    for path=tile.StrokePaths{1}
        [~,outside]=intersect(region,path{1});
        assert(~any(vecnorm(diff(outside),2,2)>1e-7),'Slanted notch was crossed');
    end
    disp('PASS: continuous polygon boundary turns, notch exclusion, coordinate invariance');
end
