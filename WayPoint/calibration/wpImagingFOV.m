function [fov,calibration]=wpImagingFOV(zoom)
% Optical image footprint only. Does not change ablation/galvo calibration.
    validateattributes(zoom,{'numeric'},{'scalar','finite','real','positive'});
    calibration=wpObjectiveProfile();
    if isempty(calibration.Coefficient_um)
        error('WPOptics:Uncalibrated','%s needs a micrometer calibration.',calibration.Name);
    end
    fov=repmat(calibration.Coefficient_um/zoom,1,2);
    if nargout<2,return;end
    file=fullfile(fileparts(mfilename('fullpath')),'imaging-geometry.json');
    if ~isfile(file),return;end
    legacy=jsondecode(fileread(file));
    if ~strcmp(calibration.Id,'olympus-20x-095w'),return;end
    names=fieldnames(legacy);
    for k=1:numel(names),calibration.(names{k})=legacy.(names{k});end
    validateattributes(calibration.ReferenceZoom,{'numeric'},{'scalar','positive','finite'});
    validateattributes(calibration.FOV_um,{'numeric'},{'numel',2,'positive','finite'});
    % Use the shared optical calibration for all planning and conversions.
    % The file retains provenance and legacy tile correction metadata.
end
