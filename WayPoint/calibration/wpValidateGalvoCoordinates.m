function wpValidateGalvoCoordinates(x_um,y_um)
% Validate tile-local galvo coordinates against the objective's maximum FOV.
    fov=zoom2microns(1);
    half=fov/2;
    if any(~isfinite(x_um(:)))||any(~isfinite(y_um(:)))|| ...
            any(abs(x_um(:))>half+1e-8)||any(abs(y_um(:))>half+1e-8)
        error('WPOptics:GalvoField', ...
            'Coordinates must lie within +/-%.3f um for the selected objective maximum field of view.',half);
    end
end
