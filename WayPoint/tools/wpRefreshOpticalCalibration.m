function report=wpRefreshOpticalCalibration(app)
% Refresh optical dimensions only; never acquire or command any axis.
    if nargin>0&&~isempty(app)
        assert(strcmpi(app.hSI.acqState,'idle'),'Refresh only while ScanImage is idle.');
        assert(~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true),'A WP scan is active.');
    end
    zoom=[1 1.3 2 4 8 16];
    [fx,fy]=zoom2microns(zoom);[zx,zy]=microns2zoom(fx,fy);
    assert(max(abs(zx-zoom))<1e-9&&max(abs(zy-zoom))<1e-9);
    profile=wpObjectiveProfile();
    [angle,~,model]=micronsToDegrees([0 50 100],[0 50 100]);
    expected=[0 50 100]*(20.0998*.9/profile.Coefficient_um);
    assert(max(abs(angle-expected))<1e-6,'Galvo conversion differs from optical calibration.');
    report=struct('Zoom',zoom,'FOV_um',fx,'DegreesAt100um',angle(end), ...
        'Model',model,'ConversionFile',which('zoom2microns'),'AppRefreshed',false);
    if nargin>0&&~isempty(app)
        app.Settings.ZoomFactor=app.Zoom_Factor_Spinner.Value;
        app.Settings.ObjectiveCalibration=profile;
        app.Settings.FOVSize_um=zoom2microns(app.Settings.ZoomFactor);
        app.hStage=app.hStage.UpdateStagePlot(app);
        refresh=getappdata(app.UIFigure,'WPDesignRefresh');
        if isa(refresh,'function_handle'),refresh();end
        report.AppRefreshed=true;
    end
    disp(report);
    fprintf('PASS: optical FOV, inverse zoom and galvo conversion; no hardware commands issued.\n');
end
