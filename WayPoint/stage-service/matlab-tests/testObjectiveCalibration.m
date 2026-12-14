function testObjectiveCalibration()
    keys={'ObjectiveId',matlab.lang.makeValidName('AblationMinZoom_olympus-20x-095w'), ...
        matlab.lang.makeValidName('AblationMinZoom_olympus-10x-030')};
    had=cellfun(@(key)ispref('WayPoint',key),keys);old=cell(size(keys));
    for k=find(had),old{k}=getpref('WayPoint',keys{k});end
    guard=onCleanup(@()restore(keys,had,old)); %#ok<NASGU>
    setpref('WayPoint',keys{2},1);setpref('WayPoint',keys{3},1);
    setpref('WayPoint','ObjectiveId','olympus-20x-095w');
    z=[1 1.3 2 4 8 16 40];[x,y]=zoom2microns(z);
    assert(max(abs(x-820.10716804./z))<1e-9 && isequal(x,y));
    [zx,zy]=microns2zoom(x,y);assert(max(abs(zx-z))<1e-9 && isequal(zx,zy));
    [fov,p]=wpImagingFOV(2);assert(strcmp(p.Id,'olympus-20x-095w') && abs(fov(1)-x(3))<1e-9);
    [theta,~,~]=micronsToDegrees(100,100);assert(abs(theta-100*20.0998*.9/820.10716804)<1e-6);
    setpref('WayPoint','ObjectiveId','olympus-10x-030');
    p=wpObjectiveProfile();C=1646.291267676838;assert(p.Coefficient_um==C);
    [x,y]=zoom2microns(z);assert(max(abs(x-C./z))<1e-9&&isequal(x,y));
    [zx,zy]=microns2zoom(x,y);assert(max(abs(zx-z))<1e-9&&isequal(zx,zy));
    [theta,~,~]=micronsToDegrees(100,100);assert(abs(theta-100*20.0998*.9/C)<1e-6);
    [fov,p]=wpImagingFOV(2);assert(strcmp(p.Id,'olympus-10x-030')&&max(abs(fov-C/2))<1e-9);
    wpValidateGalvoCoordinates([-700 700],[0 0]);
    expect(@()wpValidateGalvoCoordinates([0 824],[0 0]),'WPOptics:GalvoField');
    setpref('WayPoint','ObjectiveId','olympus-20x-095w');
    expect(@()wpValidateGalvoCoordinates([0 500],[0 0]),'WPOptics:GalvoField');
    setpref('WayPoint','ObjectiveId','olympus-10x-030');
    setpref('WayPoint',keys{3},4);
    [fov,effective]=wpAblationFOV(1.3);assert(effective==4&&abs(fov-C/4)<1e-9);
    [fov,effective]=wpAblationFOV(10);assert(effective==10&&abs(fov-C/10)<1e-9);
    assert(abs(zoom2microns(1)-C)<1e-9,'Ablation cutoff changed imaging FOV');
    wpValidateAblationPaths({{[-200 0;200 0]}});
    expect(@()wpValidateAblationPaths({{[0 0;210 0]}}),'WPOptics:AblationField');
    % A cutoff change invalidates an existing Design plan and reduces tiling fields.
    scene=WPDesignScene;scene.addChannel([0 0 0],[900 0 0],10);
    recipe=struct('ScanSpeed_mm_s',80,'Power_pct',0,'XYResolution_um',2,'ZStep_um',2,'TileOverlap_um',10);
    design=WPDesignController(scene);optics=struct('Zoom',1.3,'DeepFirst',true,'BeamWaist',.8);
    design.prepare(recipe,optics);assert(design.PlanIsCurrent);
    part=design.hScanPlan.Objects{1};assert(part.Config.Zoom==4&&abs(part.Config.FOV_um-C/4)<1e-9);
    assert(numel(part.Tiles)>1);
    setpref('WayPoint',keys{3},8);assert(~design.PlanIsCurrent);
    setpref('WayPoint','ObjectiveId','olympus-20x-095w');
    [fov,effective]=wpAblationFOV(1.3);assert(effective==1.3&&abs(fov-820.10716804/1.3)<1e-9);
    tile=struct('FOV',[777.170613236187 777.170613236187],'Key','capture:C:/old.tif');
    f=wpDesignTileFOV(tile);assert(max(abs(f-820.10716804/1.3))<1e-6);
    disp('PASS: both objectives, inverse zoom, imaging/galvo scale, per-objective cutoff, tiling, stale plans and legacy path guard');
end
function expect(fn,id)
    try,fn();catch ME,assert(strcmp(ME.identifier,id));return;end
    error('Test:MissingError','Expected %s',id);
end
function restore(keys,had,old)
    for k=1:numel(keys)
        if had(k),setpref('WayPoint',keys{k},old{k});elseif ispref('WayPoint',keys{k}),rmpref('WayPoint',keys{k});end
    end
end
