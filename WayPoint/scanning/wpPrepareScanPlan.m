function wpPrepareScanPlan(app,buildPlan)
% Prepare the selected scene object without moving any hardware.
    if nargin<2, buildPlan=@sliceObject; end
    index=selectedSceneObjectIndex(app);
    if isempty(index), error('WPScan:Selection','Select an object before slicing.'); end
    object=app.hScene.hObjects{index};
    plan=buildPlan(object,app.Config);
    if plan.IsExtrusionTemplate
        if strcmp(object.Kind,'image')
            levels=object.XYZ(3);
        else
            range=object.ZRange; step=object.ScanSettings.scan_z_spacing_um;
            levels=range(1):step:range(2);
            if isempty(levels) || abs(levels(end)-range(2))>1e-9, levels(end+1)=range(2); end
        end
        for t=1:numel(plan.Tiles)
            plan.Tiles(t).Z=levels;
            fields={'PathsXY_um','PathInfo','RectangleOrders','Rectangles','RectanglesCenterWH_um'};
            for f=1:numel(fields)
                name=fields{f};
                if isfield(plan.Tiles,name)
                    plan.Tiles(t).(name)=repmat(plan.Tiles(t).(name)(1),1,numel(levels));
                end
            end
        end
    end
    plan.IsExtrusionTemplate=false;
    plan.Execution=struct('Object',object,'ScanSettings',object.ScanSettings, ...
        'ObjectiveId',app.Config.ObjectiveId,'Scanning',app.Config.Scanning);
    app.hScanPlan=plan;
    app.ScanStatusLabel.Text=sprintf('Prepared %d tiles for %s',numel(plan.Tiles),object.Name);
end
