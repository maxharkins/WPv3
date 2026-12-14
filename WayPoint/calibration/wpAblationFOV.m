function [fov,zoom]=wpAblationFOV(zoom)
% Centered optical field usable for direct galvo ablation, in microns.
    if nargin<1,zoom=1.3;end
    validateattributes(zoom,{'numeric'},{'scalar','real','finite','positive'});
    profile=wpObjectiveProfile();
    zoom=max(zoom,profile.AblationMinZoom);
    [fx,fy]=zoom2microns(zoom);
    fov=min(fx,fy);
end
