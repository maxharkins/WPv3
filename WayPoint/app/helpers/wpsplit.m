function wpsplit()
% Stage the split telescope for review only. No slicing, motion or exposure.
    app=wpResolveStageApp();
    assert(strcmpi(app.hSI.acqState,'idle'),'ScanImage must be idle.');
    assert(~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true),'A scan is active.');
    design=app.hDesign;scene=design.hScene;
    assert(numel(scene.Objects)==1&&strcmp(scene.Objects{1}.Name,'Keplerian_0p5x_V2_100um_base.stl'), ...
        'Expected the original telescope placement; refusing to replace a different scene.');
    original=scene.snapshot();old=scene.Objects{1}.Points;
    lo=min(old,[],1);hi=max(old,[],1);
    assert(abs(hi(1)-lo(1)-8500)<.01&&abs(hi(3))<.01,'Original placement differs.');
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    folder=fullfile(root,'build','live-scan');if ~isfolder(folder),mkdir(folder);end
    backup=fullfile(folder,['before-split-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '.mat']);
    save(backup,'original','-v7.3');
    source='C:\Users\SCIENTIFICA\Box\Zhang&Brown\Scan Objects\STLs\keplarian_telescope';
    metadata=jsondecode(fileread(fullfile(source,'Keplerian_coverslip_coordinates.json')));
    recipe=struct('ScanSpeed_mm_s',80,'Power_pct',67,'XYResolution_um',.8,'ZStep_um',2,'TileOverlap_um',10);
    staged=WPDesignScene;staged.Tiles=scene.Tiles;staged.ViewZ=0;
    % The previous lens's flat face is X=0.9512965083122253 mm in
    % the original full model; the replacement face is X=+0.3 mm.
    originXY=[lo(1)+1000*(.9512965083122253-.3),mean([lo(2),hi(2)])];
    report=struct('Backup',backup,'Objects',[]);
    for k=1:2
        lens=metadata.lenses(k);mesh=parseSTLFile(fullfile(source,lens.file));
        points=mesh.xyz*1000;
        points(:,2:3)=-points(:,2:3); % 180 degrees around X: pad at Z=0.
        points(:,1:2)=points(:,1:2)+originXY+1000*lens.placement_mm(1:2).';
        points(:,3)=points(:,3)-max(points(:,3));
        index=staged.addMesh(points,mesh.faces,lens.file);
        staged.setMeshFill(index,true);staged.setScanSettings(index,recipe);
        assert(max(points(:,3))==0&&min(points(:,3))<0);
        report.Objects(k).Name=lens.file;
        report.Objects(k).Bounds_um=[min(points,[],1);max(points,[],1)];
        report.Objects(k).Recipe=recipe;
    end
    scene.restore(staged.snapshot());design.clearPlan();
    if isappdata(app.UIFigure,'WPGuideJob'),rmappdata(app.UIFigure,'WPGuideJob');end
    win=design.hWindow;setappdata(win,'Dirty',true);
    select=getappdata(win,'Select');select(1);
    refresh=getappdata(win,'Refresh');refresh();
    anchor=findall(win,'Tag','DesignMeshAnchorChoice');
    if numel(anchor)==1
        anchor.Value='max';anchor.ValueChangedFcn(anchor,[]);
    end
    fid=fopen(fullfile(folder,'split-placement.json'),'w');assert(fid>=0);
    guard=onCleanup(@()fclose(fid)); %#ok<NASGU>
    fwrite(fid,jsonencode(report,'PrettyPrint',true),'char');
    designScene=scene.snapshot();save(fullfile(folder,'split-telescope-scene.mat'),'designScene','-v7.3');
    fprintf('SPLIT STAGED: object 1 then object 2; both Max Z=0. No motion or exposure.\n');
    disp(report.Objects);
end
