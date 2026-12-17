function plan=wpBuildMosaicPlan(app,region,overlap,saveRoot)
% Hardware-free mosaic planning using the current objective calibration.
    validateattributes(region,{'numeric'},{'vector','numel',4,'real','finite'});
    region=reshape(region,1,4);
    assert(all(region(3:4)>region(1:2)),'WPMosaic:Region','XY bounds must have positive area.');
    if nargin<3, overlap=20; end
    if nargin<4, saveRoot=''; end
    settings=wpScanImageMosaicSettings(app.hSI);
    zs=unique(settings.ZSeries_um,'stable');
    profile=wpObjectiveProfile(app.Config.ObjectiveId);
    assert(~isempty(profile.Coefficient_um),'WPMosaic:Calibration','Calibrate the selected objective first.');
    zoom=app.Config.Imaging.Zoom;
    validateattributes(zoom,{'numeric'},{'scalar','real','finite','>=',1});
    fov=profile.Coefficient_um/zoom;
    validateattributes(zs,{'numeric'},{'vector','nonempty','real','finite'});
    validateattributes(overlap,{'numeric'},{'scalar','real','finite','>=',0,'<',fov-1});
    count=max(1,ceil(max(0,region(3:4)-region(1:2)-(fov-1))/(fov-overlap-1))+1);
    assert(prod(count)<=1000 && prod(count)*numel(zs)<=20000, ...
        'WPMosaic:Size','Mosaic exceeds 1000 tiles or 20000 planes.');
    kind='mosaic-stack'; if isscalar(zs), kind='mosaic'; end
    plan=getStagePlan(region,fov,overlap,kind,zs);
    assert(numel(plan.Tiles)<=1000 && numel(plan.Tiles)*numel(zs)<=20000, ...
        'WPMosaic:Size','Mosaic exceeds 1000 tiles or 20000 planes.');
    plan.Imaging=struct('Zoom',zoom,'Objective',profile,'NativeScanImage',true, ...
        'ScanImageSettings',settings,'SaveRoot',char(saveRoot),'Region_um',region);
    plan.Execution=struct('Scanning',app.Config.Scanning);
    plan.AcquisitionKind='mosaic';
end
