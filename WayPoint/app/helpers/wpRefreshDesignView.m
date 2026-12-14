function win=wpRefreshDesignView(app)
% Rebuild Design callbacks while preserving the existing in-memory scene/plan.
% Does not restart ScanImage, reconnect hardware, acquire, or move any axis.
    if nargin<1,app=[];end
    app=wpResolveStageApp(app);
    assert(strcmpi(app.hSI.acqState,'idle'),'WPDesign:Busy','Stop acquisition before refreshing Design.');
    assert(~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true), ...
        'WPDesign:Busy','Wait for the WayPoint scan to finish before refreshing Design.');
    design=app.hDesign;scene=design.hScene;
    dirty=false;
    if isgraphics(design.hWindow)
        dirty=isequal(getappdata(design.hWindow,'Dirty'),true);delete(design.hWindow);
    end
    win=wpOpenDesignWorkspace(app,true,dirty);
    assert(isequal(design.hScene,scene),'WPDesign:Scene','Design scene changed while refreshing the view.');
    fprintf('Design view refreshed; scene and ScanImage session preserved. Window undo history was reset.\n');
end
