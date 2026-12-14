# Objective calibration

`objective-profiles.json` contains the current 20x/0.95 W and 10x/0.30 fits.
Each lens directory contains its measurement table and calibration notes.

`zoom2microns` returns full square-field width as coefficient / zoom.
`microns2zoom` is its inverse. `micronsToDegrees` uses the selected optical
scale and the scanner angular field of 20.0998 * 0.9 degrees at zoom 1.
`wpObjectiveProfile` reads the profile JSON beside this file, independently
of the working directory. Both axes assume the same optical scale.
