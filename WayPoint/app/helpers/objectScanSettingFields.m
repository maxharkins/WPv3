function fields = objectScanSettingFields()
    % Stored parameter name and its corresponding App Designer component.
    fields = {
        'scan_speed_mm_s',       'ScanSpeedEditField'
        'power_pct',             'LaserPowerEditField'
        'scan_hatch_spacing_um', 'HatchSpacingEditField'
        'scan_z_spacing_um',     'ZSpacingEditField'
        'slice_xy_resolution_um','XYSlicingResolutionEditField'
        'slice_z_resolution_um', 'ZSlicingResolutionEditField'
        'scan_tile_overlap_um',  'ScanTileOverlapEditField'
    };
end
