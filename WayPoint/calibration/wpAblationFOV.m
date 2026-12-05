function [fov,zoom]=wpAblationFOV(zoom)
% Centered optical field usable for direct galvo ablation, in microns.
    if nargin<1,zoom=1.3;end
    [fx,fy]=zoom2microns(zoom);
    fov=min(fx,fy);
end
