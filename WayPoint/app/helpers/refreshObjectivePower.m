function refreshObjectivePower(app)
% Show objective-exit power for the displayed percent using the loaded fit.
    app.ObjectivePowerValueLabel.Text = '—';
    app.ObjectivePowerValueLabel.Tooltip = 'Load a Pockels cell calibration to display objective power.';
    if ~isstruct(app.Config) || ~isfield(app.Config,'PockelsCalibration'), return; end
    cal = app.Config.PockelsCalibration;
    if ~isstruct(cal) || ~isfield(cal,'percentToPowerObjective_mW') || ...
            ~isa(cal.percentToPowerObjective_mW,'function_handle'), return; end
    mW = cal.percentToPowerObjective_mW(app.LaserPowerEditField.Value);
    if isscalar(mW) && isfinite(mW) && mW >= 0
        app.ObjectivePowerValueLabel.Text = sprintf('%.1f mW',mW);
        app.ObjectivePowerValueLabel.Tooltip = 'Calibrated objective-exit power';
    end
end
