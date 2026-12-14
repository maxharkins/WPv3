function testDesignMeshVolume()
% Filled mesh cross-sections, holes, tiling, rigid placement and persistence.
    % Intersecting imported rings are repaired explicitly, without leaking
    % changes to the caller's warning policy or concealing unrelated errors.
    warningId='MATLAB:polyshape:repairedBySimplify';
    warningState=warning('query',warningId);
    [ring,repaired]=wpMeshSlicePolygon([0 0;2 2;0 2;2 0]);
    assert(repaired&&abs(area(ring)-2)<1e-9);
    assert(isequal(warningState,warning('query',warningId)));
    [~,repaired]=wpMeshSlicePolygon([0 0;2 0;2 2;0 2]);assert(~repaired);
    [v,f]=box([0 0 0],[40 30 10]);
    cfg=struct('ZStep_um',3,'BeamWaist_um',.8,'BeamOverlap',0,'XYResolution_um',2, ...
        'ScanSpeed_mm_s',80,'Power_pct',0,'FOV_um',60,'Zoom',4,'TileOverlap_um',5);
    placed=wpPlaceDesignMesh(v,[130 -70],'max',100);
    assert(max(placed(:,3))==100&&min(placed(:,3))==90);
    assert(max(abs((max(placed)+min(placed))/2-[130 -70 95]))<1e-9);
    assert(max(abs((placed-placed(1,:))-(v-v(1,:))),[],'all')<1e-9);
    placed=wpPlaceDesignMesh(placed,[130 -70],'min',200);assert(min(placed(:,3))==200&&max(placed(:,3))==210);
    scene=WPDesignScene;id=scene.addMesh(v,f,'Box');scene.setMeshFill(id,true);
    plan=wpBuildDesignScenePlan(scene,cfg);assert(contains(plan.Description,'Filled STL'));
    assert(numel(plan.Tiles)==1&&numel(plan.Tiles.Z)==5);
    assert(abs(max(plan.Tiles.Z)-10)<1e-9&&min(plan.Tiles.Z)==0);
    assert(max(abs(diff(plan.Tiles.Z)))<=3&&plan.Strokes>=5);
    for zi=1:numel(plan.Tiles.Z)
        p=plan.Tiles.StrokePaths{zi}{1}+plan.Tiles.XY;
        assert(all(p(:,1)>=-1e-7&p(:,1)<=40+1e-7));
        assert(all(p(:,2)>0&p(:,2)<30));
        assert(numel(unique(p(:,2)))>=14,'Mesh was outlined instead of raster-filled');
    end
    % Source raster geometry preserves cavities; playback adds fast beam-on travel.
    [inner,fi]=box([10 8 2],[30 22 8]);
    hollow=WPDesignScene;id=hollow.addMesh([v;inner],[f;fi+8],'Hollow');hollow.setMeshFill(id,true);
    h=wpBuildDesignScenePlan(hollow,cfg);
    for t=1:numel(h.Tiles)
        for zi=1:numel(h.Tiles(t).Z)
            if h.Tiles(t).Z(zi)<=2||h.Tiles(t).Z(zi)>=8,continue;end
            for path=h.Tiles(t).StrokePaths{zi}
                points=path{1}+h.Tiles(t).XY;
                for j=1:size(points,1)-1
                    samples=points(j,:)+(points(j+1,:)-points(j,:)).*linspace(0,1,21)';
                    inside=samples(:,1)>10+1e-6&samples(:,1)<30-1e-6&samples(:,2)>8+1e-6&samples(:,2)<22-1e-6;
                    assert(~any(inside),'An exposed raster turn crossed a cavity');
                end
            end
        end
    end
    % Larger-than-FOV meshes are clipped into multiple fields.
    large=WPDesignScene;[lv,lf]=box([0 0 0],[120 30 10]);id=large.addMesh(lv,lf,'Wide');large.setMeshFill(id,true);
    wide=wpBuildDesignScenePlan(large,cfg);assert(numel(wide.Tiles)>1);
    for t=1:numel(wide.Tiles)
        for seg=wide.Tiles(t).Segments,assert(all(abs(seg{1}(:))<=cfg.FOV_um/2-4.9));end
    end
    copy=WPDesignScene;copy.restore(scene.snapshot());assert(copy.Objects{1}.FillEnabled);
    scene.setMeshFill(1,false);outline=wpBuildDesignScenePlan(scene,cfg);assert(contains(outline.Description,'contour only'));
    open=WPDesignScene;id=open.addMesh(v,f(2:end,:),'Open');open.setMeshFill(id,true);
    try,wpBuildDesignScenePlan(open,cfg);error('Test:MissingError','Open mesh accepted');
    catch ME,assert(strcmp(ME.identifier,'WPDesign:OpenMesh'));end
    fprintf('PASS: filled STL slices, endpoint planes, cavity raster preservation, field clipping, rigid Min/Max placement, mode persistence and open-mesh rejection\n');
end
function [v,f]=box(lo,hi)
    v=[0 0 0;1 0 0;1 1 0;0 1 0;0 0 1;1 0 1;1 1 1;0 1 1].*(hi-lo)+lo;
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
end
