function [fov,calibration]=wpImagingFOV(zoom)
% Optical image footprint only. Does not change ablation/galvo calibration.
    validateattributes(zoom,{'numeric'},{'scalar','finite','real','positive'});
    [x,y]=zoom2microns(zoom);fov=[x y];calibration=[];
    file=fullfile(fileparts(mfilename('fullpath')),'imaging-geometry.json');
    if ~isfile(file),return;end
    calibration=jsondecode(fileread(file));
    validateattributes(calibration.ReferenceZoom,{'numeric'},{'scalar','positive','finite'});
    validateattributes(calibration.FOV_um,{'numeric'},{'numel',2,'positive','finite'});
    % Use the shared optical calibration for all planning and conversions.
    % The file retains provenance and legacy tile correction metadata.
end
