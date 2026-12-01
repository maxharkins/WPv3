function [stageSize] = getFOVSizeFromZoom(zoomFactor)
    if ~isnumeric(zoomFactor)
        zoomFactor = zoomFactor.Zoom_Factor_Spinner.Value;
    end
    
    focalSize_um = zoom2microns(zoomFactor);
    stageSize = [focalSize_um, focalSize_um];    
end
