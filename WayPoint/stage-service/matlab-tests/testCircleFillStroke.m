function testCircleFillStroke()
% Actual fill/stroke exposure geometry, persistence, editor and review.
    cfg=struct('ZStep_um',5,'BeamWaist_um',2,'BeamOverlap',.2,'FOV_um',150, ...
        'Dwell_s',1e-5,'Power_pct',10,'Zoom',2,'AllowUnsyncedBeam',false);
    scene=WPDesignScene;scene.addCircle([20 30],40,[100 100]);
    original=wpBuildDesignContourPlan(scene,1,cfg);assert(original.Strokes==1);
    scene.setCircleStyle(1,false,true,8);ring=wpBuildDesignContourPlan(scene,1,cfg);
    radii=pathRadii(ring,[20 30]);
    assert(abs(max(radii)-23)<1e-7&&abs(min(radii)-17)<1e-7);
    assert(all(radii-1>=16-1e-7)&&all(radii+1<=24+1e-7),'Beam footprint leaves the stroke band');
    assert(max(diff(sort(radii)))<=ring.Sampling_um+1e-7,'Stroke has radial gaps');
    region=scene.circleRegion(1);assert(~isinterior(region,20,30)&&isinterior(region,40,30));
    scene.setCircleStyle(1,true,false,8);fill=wpBuildDesignContourPlan(scene,1,cfg);
    checkRaster(fill,[20 30],19);
    assert(isinterior(scene.circleRegion(1),20,30));
    scene.setCircleStyle(1,true,true,8);both=wpBuildDesignContourPlan(scene,1,cfg);
    checkRaster(both,[20 30],23);
    % Reproduce the two filled extrusions from the reported run.
    batchScene=WPDesignScene;
    batchCfg=cfg;batchCfg.ZStep_um=2.5;batchCfg.FOV_um=630.9;
    batchCfg.TileOverlap_um=15;batchCfg.BeamWaist_um=.8;batchCfg.BeamOverlap=.33;
    batchCfg.Dwell_s=.0005;
    for x=[0 560]
        i=batchScene.addCircle([x 0],95.46,[135 165]);
        batchScene.setCircleStyle(i,true,true,0);
    end
    batch=wpBuildDesignScenePlan(batchScene,batchCfg);
    assert(numel(batch.Tiles)==2&&batch.Strokes==26);
    for t=1:2
        tile=batch.Tiles(t);
        assert(isequal(tile.Z,165:-2.5:135));
        assert(all(cellfun(@(paths)isequal(paths,tile.StrokePaths{1}),tile.StrokePaths)));
    end
    saved=scene.snapshot();copy=WPDesignScene;copy.restore(saved);
    assert(copy.Objects{1}.FillEnabled&&copy.Objects{1}.StrokeEnabled&&copy.Objects{1}.StrokeWidth_um==8);
    copy.transform(1,[0 0 0],[2 2 1],0);assert(copy.Objects{1}.StrokeWidth_um==16);
    legacy=saved;legacy.Objects{1}=rmfield(legacy.Objects{1},{'FillEnabled','StrokeEnabled','StrokeWidth_um'});
    copy.restore(legacy);assert(~copy.Objects{1}.FillEnabled&&copy.Objects{1}.StrokeWidth_um==0);
    copy.Objects=legacy.Objects;copy.ensureCircleStyles();
    assert(~copy.Objects{1}.FillEnabled&&copy.Objects{1}.StrokeEnabled&&copy.Objects{1}.StrokeWidth_um==0);
    scene.setCircleStyle(1,false,false,8);expect(@()wpBuildDesignContourPlan(scene,1,cfg),'WPDesign:Style');
    scene.setCircleStyle(1,false,true,1);expect(@()wpBuildDesignContourPlan(scene,1,cfg),'WPDesign:StrokeWidth');
    scene.setCircleStyle(1,false,true,2);one=wpBuildDesignContourPlan(scene,1,cfg);assert(one.Strokes==1);
    scene.Objects{1}.ZRange=[100 110];multi=wpBuildDesignContourPlan(scene,1,cfg);assert(numel(multi.Tiles.Z)==3&&multi.Strokes==3);
    win=wpOpenDesignWorkspace([]);cleanup=onCleanup(@()deleteIfValid(win));
    ui=getappdata(win,'Scene');ui.addCircle([0 0],40,[0 0]);select=getappdata(win,'Select');select(1);
    fillBox=findobj(win,'Tag','DesignCircleFill');strokeBox=findobj(win,'Tag','DesignCircleStroke');width=findobj(win,'Tag','DesignCircleStrokeWidth');
    fillBox.Value=true;fillBox.ValueChangedFcn(fillBox,[]);assert(ui.Objects{1}.FillEnabled);
    strokeBox.Value=false;strokeBox.ValueChangedFcn(strokeBox,[]);assert(~ui.Objects{1}.StrokeEnabled&&strcmp(width.Enable,'off'));
    strokeBox.Value=true;strokeBox.ValueChangedFcn(strokeBox,[]);width.Value=6;width.ValueChangedFcn(width,[]);
    assert(ui.Objects{1}.StrokeWidth_um==6);
    undo=findobj(win,'Text','Undo');undo.ButtonPushedFcn(undo,[]);assert(ui.Objects{1}.StrokeWidth_um==0);
    redo=findobj(win,'Text','Redo');redo.ButtonPushedFcn(redo,[]);assert(ui.Objects{1}.StrokeWidth_um==6);
    review=wpOpenDesignContourReview([],ui,1);reviewCleanup=onCleanup(@()deleteIfValid(review));
    preview=getappdata(review,'Preview');preview();p=getappdata(review,'Plan');assert(p.DesignObject.FillEnabled&&p.DesignObject.StrokeWidth_um==6);
    disp('PASS: actual disk fill, centered stroke, combined union, beam compensation, Z planes, migration, style controls, undo/redo, review');
end
function checkRaster(plan,center,radius)
    assert(plan.Strokes==1,'Expected one raster for a filled circle in one field');
    tile=plan.Tiles;
    path=tile.StrokePaths{1}{1};
    world=path+tile.XY-center;
    assert(all(vecnorm(world,2,2)<=radius+1e-7));
    a=world(1:2:end,:);b=world(2:2:end,:);
    assert(all(abs(a(:,2)-b(:,2))<1e-7));
    assert(all(diff(a(:,2))>0&diff(a(:,2))<=plan.Sampling_um+1e-7));
    assert(any(abs(a(:,2))<1e-7)&&abs(min(a(:,2))+radius)<1e-5&&abs(max(a(:,2))-radius)<1e-5);
    assert(all(b(1:2:end,1)>a(1:2:end,1))&&all(b(2:2:end,1)<a(2:2:end,1)));
    assert(abs(plan.ExposedLength_um-sum(vecnorm(diff(path),2,2)))<1e-7);
end
function radii=pathRadii(plan,center)
    radii=[];
    for ti=1:numel(plan.Tiles)
        paths=plan.Tiles(ti).StrokePaths{1};
        for k=1:numel(paths)
            xy=paths{k}+plan.Tiles(ti).XY-center;r=vecnorm(xy,2,2);
            assert(max(r)-min(r)<1e-7,'A pass connected different rings');
            radii(end+1)=mean(r); %#ok<AGROW>
        end
    end
end
function expect(action,id)
    try,action();catch ME,assert(strcmp(ME.identifier,id),'Unexpected error: %s',ME.message);return;end
    error('Test:Expected','Expected %s',id);
end
function deleteIfValid(win),if isgraphics(win),delete(win);end,end
