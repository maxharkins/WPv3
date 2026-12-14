# Pockels cell power calibration

The toolbar opens the picker ported from main: five recent calibrations across
Box/Zhang&Brown/Experiments/YYYY/YYYY-MM-DD_name/calibration, with saved plot
previews, Browse, Load Selected and Recalibrate. New runs save MAT, metadata
and PNG artifacts to today's experiment calibration folder.

The refactored app stores the loaded calibration and path in Config and refreshes
the objective power readout. Offline figure callers can import but cannot measure.
Recalibration uses command-window prompts and the connected ScanImage beam.

Measurement cleanup blanks the beam on exit. Reference powers must be positive;
objective measurement requires a separate readiness confirmation with the beam
blanked between locations. The fit is sin-squared in both conversion directions.

Remaining limitations inherited from main: RMSE acceptance is recorded rather
than enforced; imports identify the model by its tag/equation rather than fully
validating it; objective identity is not recorded in historical calibration files. New runs
record ObjectiveCalibration; the picker rejects a known objective mismatch and
warns when a historical file has no objective identity.
Recalibrate after changing objectives. The toolbox-free fit is unconstrained.
