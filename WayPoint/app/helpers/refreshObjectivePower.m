function refreshObjectivePower(app)
% Objective power combines shared response and selected lens transmission.
    app.ObjectivePowerValueLabel.Text = '—';
    app.ObjectivePowerValueLabel.Tooltip = 'Load a Pockels response and measure objective transmission.';
    if isstruct(app) && ~isfield(app,'Config'), return; end
    if ~isstruct(app.Config) || ~isfield(app.Config,'PowerCalibration'), return; end
    try
        [downstream,mW] = wpPowerAtPercent(app.Config.PowerCalibration, ...
            app.LaserPowerEditField.Value,app.Config.Acquisition.ObjectiveId);
        if isscalar(mW) && isfinite(mW) && mW >= 0
            app.ObjectivePowerValueLabel.Text = sprintf('%.1f mW',mW);
            app.ObjectivePowerValueLabel.Tooltip = 'Shared Pockels response × objective transmission';
        else
            app.ObjectivePowerValueLabel.Tooltip = sprintf( ...
                'Downstream power: %.1f mW. No transmission measurement for this objective.',downstream);
        end
    catch ME
        app.ObjectivePowerValueLabel.Tooltip = ['Calibration unavailable: ' ME.message];
    end
end
