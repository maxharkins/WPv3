# Pockels cell power calibration

The toolbar picker lists five recent calibration artifacts under
Box/Zhang&Brown/Experiments/YYYY/YYYY-MM-DD_name/calibration. It supports
saved plot previews, Browse, Load Selected, Recalibrate, and Measure transmission.

## Shared response and objective transmission

`Config.PowerCalibration.Response` holds the shared downstream sin-squared fit:
`P_downstream_W = A*sin(omega*percent + phi)^2 + D`.
`Config.PowerCalibration.Transmissions` holds independent records keyed by
objective ID, with `Transmission = objectivePower_W / downstreamPower_W`,
reference readings and measurement time. The ratio assumes the same optical
path configuration; remeasure it if that path changes.

`wpPowerAtPercent` evaluates the shared response, then applies the selected
objective's transmission. Switching objectives retains the response and all
loaded transmission records. Without matching transmission, downstream power
remains calculable and objective power is unavailable. No scan command is changed.

Recalibrate retains the existing combined workflow: measure transmission, then
sweep downstream command percentages. Measure transmission performs only the
two reference measurements for the selected lens and preserves the response.
Both require explicit readiness prompts; cleanup commands zero power on exit.
New transmission-only MAT files contain a `TransmissionRecord` with raw readings.
Combined runs retain the historical MAT schema, metadata log and PNG for compatibility.

Imports validate finite physical fit coefficients rather than trusting a model
label or saved conversion function. Historical combined files contribute a shared
response and, when objective identity is recorded, that objective's transmission.
Unidentified historical files contribute only the response. A file for another
objective is accepted: its response is shared and its transmission is retained
under the recorded objective, never applied to the current lens by default.
Load the desired response file and any additional transmission files each session.

RMSE acceptance is recorded rather than enforced. The toolbox-free fitting
fallback is unconstrained, but nonphysical coefficients are rejected before saving and on import.
This code does not verify the physically installed objective or optical path.

## Microscope settings

SettingsPushTool opens a single session-only settings window backed by
`Config.ObjectiveId`, `Config.Imaging.Zoom`, `Config.Scanning.Zoom` (both zooms
initially 1.3), and `Config.Scanning.StartZStack` (Deep/Superficial). Objective selection
updates the power readout using the matching transmission. It does not change
MATLAB's global objective preference. Zoom, FOV, galvo bounds, mosaic acquisition,
and scanning Z order are not connected to execution yet.
