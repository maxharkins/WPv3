function testContinuousAllStrokes()
% Hardware-free: scope, disk geometry, timing, saved execution updates.
    addpath('models','planning','scanning');
    paths={[0 0;10 0],[100 0;90 0]};
    segments=[0 0 10 0;100 0 90 0];
    tile=struct('XY',[0 0],'Z',[0 -1],'Segments',{{segments,segments}}, ...
        'StrokePaths',{{paths,paths}},'StrokeEdges',{{[1 1],[1 1]}});
    cfg=struct('ScanSpeed_mm_s',80,'Power_pct',0);
    plan=struct('Config',cfg,'Tiles',[tile tile],'Sampling_um',.5, ...
        'Strokes',8,'Description','Contours; blanked between independent strokes', ...
        'BlankBetweenSegments',true);
    plan.Tiles(2).XY=[200 0];
    plan=wpEnableContinuousPlan(plan);
    [p,c,seg,keys,v]=wpChannelLayerPaths(plan.Tiles(1),1,true);
    assert(numel(p)==1&&c==2&&isequal(seg,segments)&&isempty(keys));
    assert(isequal(p{1},[0 0;10 0;90 0;100 0]));
    assert(isequal(v{1},[80;1000;80]));
    assert(plan.Strokes==4&&~contains(plan.Description,'blanked between'));
    expected=4*(20/80000+80/1000000);
    est=wpEstimateChannelTime(plan);
    assert(est.WaveformGroups==4&&abs(est.Traversal_s-expected)<1e-12);
    events={};
    ops=struct('blank',@()mark('blank'),'moveXY',@(~)mark('xy'), ...
        'moveZ',@(~)mark('z'),'assertXY',@(~)[], 'expose',@expose);
    result=wpExecuteChannelPlan(plan,ops,@()false,@(~)[]);
    assert(result.completedStrokes==4&&result.completedSegments==8);
    assert(sum(strcmp(events,'expose'))==4&&sum(strcmp(events,'z'))==4);
    for k=find(strcmp(events,'xy')|strcmp(events,'z'))
        assert(k>1&&strcmp(events{k-1},'blank'));
    end
    changed=wpUpdateScanpathExecution(plan,100,0);
    [~,~,~,~,v]=wpChannelLayerPaths(changed.Tiles(1),1,true);
    assert(isequal(v{1},[100;1000;100]));

    % Same join is lazy for disk-backed STL paths; ignore old per-stroke keys.
    file=[tempname '.mat'];guard=onCleanup(@()delete(file)); %#ok<NASGU>
    counts=[1 1];pathKeys={'old-a','old-b'};length_um=20;
    save(file,'paths','segments','counts','pathKeys','length_um');
    disk=tile;disk.LayerFiles={file,file};disk.ContinuousScanSpeed_mm_s=80;
    [dp,dc,~,dk,dv]=wpChannelLayerPaths(disk,1,true);
    assert(isequal(dp,p)&&dc==2&&isempty(dk)&&isequal(dv{1},[80;1000;80]));

    % Plain raster channels also use fast connectors between raster rows.
    raster=rmfield(plan.Tiles(1),{'StrokePaths','StrokeEdges'});
    [rp,~,~,~,rv]=wpChannelLayerPaths(raster,1,false);
    assert(numel(rp)==1&&isequal(rv{1},[80;1000;80]));
    assert(isequal(rp{1},p{1}));
    % Real planners: disconnected STL islands, both backends and disk mode.
    vertices=[0 0 0;10 0 0;10 10 0;0 10 0;0 0 2;10 0 2;10 10 2;0 10 2];
    faces=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    scene=WPDesignScene;
    id=scene.addMesh([vertices;vertices+[40 0 0]],[faces;faces+8],'Disconnected boxes');
    scene.setMeshFill(id,true);
    cfg=struct('ZStep_um',1,'BeamWaist_um',.8,'BeamOverlap',0,'XYResolution_um',2, ...
        'ScanSpeed_mm_s',80,'Power_pct',0,'FOV_um',150,'Zoom',1,'TileOverlap_um',0);
    for mode={'python','matlab','disk'}
        cfg.MeshSlicer=mode{1};cfg.DiskBacked=false;
        if strcmp(mode{1},'disk'),cfg.MeshSlicer='python';cfg.DiskBacked=true;end
        mesh=wpBuildDesignMeshPlan(scene,id,cfg);
        assert(mesh.Strokes==3);
        for z=1:3
            [mp,mc,ms,~,mv]=wpChannelLayerPaths(mesh.Tiles, z,true);
            assert(numel(mp)==1&&mc==size(ms,1)&&any(mv{1}==1000));
            assert(all(mv{1}==80|mv{1}==1000));
        end
    end
    % Contour-only meshes must connect separate rings too.
    scene.setMeshFill(id,false);
    outline=wpBuildDesignContourPlan(scene,id,cfg);
    [op,~,~,~,ov]=wpChannelLayerPaths(outline.Tiles,2,true);
    assert(numel(op)==1&&any(ov{1}==1000));
    circle=WPDesignScene;circle.addCircle([0 0],10,[0 0]);
    circlePlan=wpBuildDesignContourPlan(circle,1,cfg);
    [cp,~,~,~,cv]=wpChannelLayerPaths(circlePlan.Tiles,1,true);
    assert(numel(cp)==1&&~isempty(cv));
    circle.setCircleStyle(1,false,true,4);
    ringPlan=wpBuildDesignContourPlan(circle,1,cfg);
    [cp,~,~,~,cv]=wpChannelLayerPaths(ringPlan.Tiles,1,true);
    assert(numel(cp)==1&&any(cv{1}==1000));
    % Inspector renders the same joined contour with visible fast travel.
    design=WPDesignController(scene);
    recipe=wpDesignScanRecipe(struct('ScanSpeed_mm_s',80));
    design.prepare(recipe,struct('Zoom',1,'DeepFirst',true,'BeamWaist',.8));
    inspector=wpOpenDesignScanInspector(design,1);
    inspectorGuard=onCleanup(@()delete(inspector)); %#ok<NASGU>
    assert(~isempty(findobj(inspector,'Type','line','LineStyle','--')));
    fprintf('PASS all-stroke joins, disk layers, timing, speed edits, raster and tile/Z boundaries\n');
    function mark(name),events{end+1}=name;end
    function expose(path)
        assert(isequal(path,p{1}));mark('expose');
    end
end
