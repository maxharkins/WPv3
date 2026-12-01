function fov=wpDesignTileFOV(tile)
% Correct legacy acquired tiles without changing raw pixels or measured XYZ.
    fov=tile.FOV;
    [corrected,calibration]=wpImagingFOV(1.3);
    if isempty(calibration),return;end
    captured=~isempty(regexp(tile.Key,'^[^:]+:(?:[A-Za-z]:[/\\]|/)','once'));
    if captured&&all(abs(fov(:).'-calibration.LegacyFOV_um(:).')<1e-3)
        fov=corrected;
    end
end
