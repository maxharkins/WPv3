function wpRunStageGrabs(app,stagePath)
% One finite ScanImage GRAB per XY tile, gated on confirmed movement/settling.
% Replaces frame/volume listeners that moved during continuous acquisition.
    validateattributes(stagePath,{'numeric'},{'2d','real','finite','nonempty'});
    if size(stagePath,2) < 2, error('WPStage:Path','Stage path needs X and Y columns.'); end
    if ~strcmpi(app.hSI.acqState,'idle')
        error('WPStage:AcquisitionActive','ScanImage must be idle before stage grabs.');
    end
    if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)
        error('WPStage:ScanActive','A WP stage scan is already active.');
    end
    setappdata(app.UIFigure,'WPStageScanActive',true);
    guard = onCleanup(@()release(app)); %#ok<NASGU>
    app.isCancelled = false;
    for k=1:size(stagePath,1)
        if app.isCancelled, return; end
        moveId=goToStagePath(app,stagePath,k,true);
        wpWaitForStage(app,moveId);
        wpAssertStageAt(app,stagePath(k,1:2));
        app.hSI.startGrab();
        started=tic;
        while ~strcmpi(app.hSI.acqState,'idle')
            if app.isCancelled || toc(started)>600
                app.hSI.abort();
                error('WPStage:GrabInterrupted','Grab cancelled or timed out; sequence stopped.');
            end
            pause(0.02);
        end
    end
end
function release(app)
    if isvalid(app) && isgraphics(app.UIFigure), setappdata(app.UIFigure,'WPStageScanActive',false); end
end
