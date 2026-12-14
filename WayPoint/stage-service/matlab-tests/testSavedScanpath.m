function testSavedScanpath()
% Portable geometry, placement, recipe reuse, and transactional rejection.
    folder=tempname;mkdir(folder);
    cleanup=onCleanup(@()cleanFiles(folder));
    scene=WPDesignScene;
    scene.addChannel([0 0 10],[40 0 15],4);
    p=polyshape([0 8 8 0],[0 0 8 8]);
    p=union(p,polyshape([20 28 28 20],[0 0 8 8]));
    i=scene.addPolygon(p.Vertices,[10 12],'Islands');scene.setPolygonFill(i,true);
    design=WPDesignController(scene);
    recipe=wpDesignScanRecipe(struct('ScanSpeed_mm_s',80,'Power_pct',15));
    design.DefaultScanSettings=recipe;
    design.prepare(recipe,struct('Zoom',1.3,'DeepFirst',true,'BeamWaist',.8));
    original=design.hScanPlan;
    file=fullfile(folder,'scanpath.mat');design.saveScanpath(file);
    restored=WPDesignController;restored.loadScanpath(file);
    assert(restored.PlanIsCurrent);
    assert(isequaln(restored.hScanPlan.Objects,original.Objects));
    restored.translateScanpath([100 -20 7]);
    shifted=restored.hScanPlan.Objects;
    for k=1:numel(shifted)
        assert(isequal(shifted{k}.A,original.Objects{k}.A+[100 -20 7]));
        for t=1:numel(shifted{k}.Tiles)
            a=original.Objects{k}.Tiles(t);b=shifted{k}.Tiles(t);
            assert(isequal(b.XY,a.XY+[100 -20])&&isequal(b.Z,a.Z+7));
            assert(isequal(b.Segments,a.Segments));
        end
    end
    restored.DefaultScanSettings.ScanSpeed_mm_s=1000;
    restored.DefaultScanSettings.Power_pct=27;restored.hScene.touch();
    assert(restored.updateExecutionSettings()&&restored.PlanIsCurrent);
    restored.DefaultScanSettings.ScanSpeed_mm_s=40;restored.hScene.touch();
    assert(restored.updateExecutionSettings());
    polygon=restored.hScanPlan.Objects{2};
    for t=1:numel(polygon.Tiles)
        for z=1:numel(polygon.Tiles(t).Z)
            [~,~,~,~,v,m]=wpChannelLayerPaths(polygon.Tiles(t),z,true);
            speeds=v{1};mask=m{1};
            assert(all(speeds(mask)==40)&&all(speeds(~mask)==1000));
        end
    end
    assert(all(cellfun(@(p)p.Config.Power_pct==27,restored.hScanPlan.Objects)));
    restored.saveScanpath(fullfile(folder,'moved.mat'));
    again=WPDesignController;again.loadScanpath(fullfile(folder,'moved.mat'));
    assert(isequaln(again.hScene.Objects,restored.hScene.Objects));
    restored.DefaultScanSettings.XYResolution_um=.123;restored.hScene.touch();
    assert(~restored.updateExecutionSettings()&&~restored.PlanIsCurrent);

    % Turn one prepared tile into a disk-backed fixture, then remove its cache.
    queue=original;part=queue.Objects{2};
    for t=1:numel(part.Tiles)
        for z=1:numel(part.Tiles(t).Z)
            raw=rmfield(original.Objects{2}.Tiles(t),'ContinuousScanSpeed_mm_s');
            [paths,counts,segments]=wpChannelLayerPaths(raw,z,true);
            source=fullfile(folder,sprintf('source_%d_%d.mat',t,z));
            pathKeys={};length_um=sum(cellfun(@(p)sum(vecnorm(diff(p),2,2)),paths));
            save(source,'paths','counts','segments','pathKeys','length_um');part.Tiles(t).LayerFiles{z}=source;
        end
    end
    queue.Objects{2}=part;
    diskFile=fullfile(folder,'disk.mat');
    wpSavePreparedScanpath(diskFile,queue,scene.snapshot(),recipe);
    for t=1:numel(part.Tiles)
        for z=1:numel(part.Tiles(t).Z),delete(part.Tiles(t).LayerFiles{z});end
    end
    disk=WPDesignController;disk.loadScanpath(diskFile);
    tile=disk.hScanPlan.Objects{2}.Tiles(1);data=wpReadScanLayer(tile,1);
    assert(isequal(data.segments,original.Objects{2}.Tiles(1).Segments{1}));
    disk.translateScanpath([1 2 3]);disk.saveScanpath(fullfile(folder,'disk-again.mat'));
    before=disk.hScene.snapshot();
    v=load(file,'scanpath');scanpath=v.scanpath;scanpath.Queue.ObjectiveCalibration.Id='wrong';
    bad=fullfile(folder,'bad.mat');save(bad,'scanpath');
    rejected=false;
    try
        disk.loadScanpath(bad);
    catch e
        rejected=strcmp(e.identifier,'WPScan:Calibration');
    end
    assert(rejected&&isequaln(before,disk.hScene.snapshot()));
    % Exercise real Python mesh metadata, repeated layer files, and tiling.
    mesh=WPDesignScene;
    v=[0 0 0;80 0 0;80 30 0;0 30 0;0 0 10;80 0 10;80 30 10;0 30 10];
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    mesh.addMesh(v,f,'Saved mesh');mesh.setMeshFill(1,true);
    cfg=original.Objects{1}.Config;cfg.FOV_um=60;cfg.Zoom=4;
    cfg.XYResolution_um=2;cfg.ZStep_um=3;cfg.TileOverlap_um=5;cfg.DiskBacked=true;
    part=wpBuildDesignMeshPlan(mesh,1,cfg);assert(numel(part.Tiles)>1);
    queue=struct('Objects',{{part}},'ObjectiveCalibration',wpObjectiveProfile());
    meshRecipe=recipe;meshRecipe.XYResolution_um=2;meshRecipe.ZStep_um=3;meshRecipe.TileOverlap_um=5;
    file=fullfile(folder,'mesh.mat');wpSavePreparedScanpath(file,queue,mesh.snapshot(),meshRecipe);
    imported=WPDesignController;imported.loadScanpath(file);assert(imported.PlanIsCurrent);
    for t=1:numel(part.Tiles)
        for z=1:numel(part.Tiles(t).Z)
            a=wpReadScanLayer(part.Tiles(t),z);
            b=wpReadScanLayer(imported.hScanPlan.Objects{1}.Tiles(t),z);
            assert(isequaln(a,b));
        end
    end
    imported.DefaultScanSettings.ScanSpeed_mm_s=20;imported.hScene.touch();
    assert(imported.updateExecutionSettings()&&imported.PlanIsCurrent);
    fprintf('PASS: saved scanpaths, independent disk layers, XYZ placement, execution edits, and calibration rejection\n');
end
function cleanFiles(folder)
    files=dir(fullfile(folder,'*.mat'));
    for k=1:numel(files),delete(fullfile(folder,files(k).name));end
    rmdir(folder);
end
