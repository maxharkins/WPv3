function StackDone(app, eventData)
    WellIdx = eventData.WellIdx;
    app.PathIdx = app.PathIdx + 1;
    if strcmp(app.ImagingType, 'ablation')
        pathObj = 'aPath';
    elseif strcmp(app.ImagingType, 'tiling')
        pathObj = 'iPath';
    end

    if app.PathIdx > size(app.hWells(WellIdx).(pathObj).Coordinates, 1)
        return;
    end
    if ~strcmpi(app.hSI.acqState,'idle')
        error('WPStage:AcquisitionActive','Stack transition requires ScanImage idle.');
    end
    path = app.hWells(WellIdx).(pathObj).Coordinates;
    moveId = goToStagePath(app,path,app.PathIdx);
    wpWaitForStage(app,moveId);
end
