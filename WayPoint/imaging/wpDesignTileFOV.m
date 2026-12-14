function fov=wpDesignTileFOV(tile)
% Correct legacy acquired tiles without changing raw pixels or measured XYZ.
    fov=tile.FOV;
    % Legacy correction belongs to the historical 20x capture, never the active lens.
    calibration=jsondecode(fileread(fullfile(fileparts(which('zoom2microns')),'imaging-geometry.json')));
    corrected=calibration.FOV_um(:).';
    if isempty(calibration),return;end
    captured=~isempty(regexp(tile.Key,'^[^:]+:(?:[A-Za-z]:[/\\]|/)','once'));
    if captured&&all(abs(fov(:).'-calibration.LegacyFOV_um(:).')<1e-3)
        fov=corrected;
    end
end
