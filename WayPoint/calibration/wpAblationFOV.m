function [fov,zoom]=wpAblationFOV()
% Centered optical field usable for direct galvo ablation, in microns.
    zoom=1.3;
    [fx,fy]=zoom2microns(zoom);
    fov=min(fx,fy);
end
