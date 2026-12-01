% Authorized integration check. Real hardware is touched only by the bounded,
% fixed-Z test after the fake ScanImage test passes.
mosaicRoot=fileparts(fileparts(mfilename('fullpath')));
addpath(fullfile(mosaicRoot,'stage-service','matlab-tests'));
testFixedZMosaic(49329);
mosaicHardwareReport=wpTestDesignerMosaicHardware(hWP);
