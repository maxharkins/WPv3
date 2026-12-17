function wpGrabMosaic(app)
    try
        assert(~isequal(getappdata(app.UIFigure,'WPScanRunning'),true), ...
            'WPScan:Running','A scan or mosaic is already running.');
        plan=getappdata(app.UIFigure,'WPMosaicPlan');
        if isempty(plan), wpConfigureMosaic(app); plan=getappdata(app.UIFigure,'WPMosaicPlan'); end
        if isempty(plan), return; end
        assert(strcmp(plan.Imaging.Objective.Id,app.Config.ObjectiveId) && ...
            plan.Imaging.Zoom==app.Config.Imaging.Zoom,'WPMosaic:StalePlan', ...
            'Objective or imaging zoom changed. Draw the mosaic again.');
        % Read ScanImage settings at acquisition time, including edits after drawing.
        plan=wpBuildMosaicPlan(app,plan.Imaging.Region_um,plan.Overlap_um);
        plan.Execution.Scanning=app.Config.Scanning;
        run=wpExecuteMosaicPlan(app,plan);
        app.ScanStatusLabel.Text=sprintf('Mosaic %s. Saved: %s',run.Status,run.Mosaic.SaveDirectory);
    catch err
        path=getappdata(app.UIFigure,'WPLastMosaicManifest');
        message=err.message;
        if ~isempty(path), message=sprintf('%s\n\nSaved mosaic record: %s',message,path); end
        uialert(app.UIFigure,message,'Mosaic acquisition');
    end
end
