function [x,y] = zoom2microns(zoomFactor)
% Square optical FOV for the selected objective, in micrometers.
    validateattributes(zoomFactor,{'numeric'},{'real','finite','positive'});
    profile=wpObjectiveProfile();
    if isempty(profile.Coefficient_um)
        error('WPOptics:Uncalibrated','%s needs a micrometer calibration.',profile.Name);
    end
    validateattributes(profile.Coefficient_um,{'numeric'},{'scalar','real','finite','positive'});
    x=profile.Coefficient_um ./ zoomFactor;
    y=x;
end
