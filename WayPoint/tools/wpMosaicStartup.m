% User-requested startup, with channel 3 exclusively enabled.
diary(fullfile(fileparts(fileparts(mfilename('fullpath'))),'build','live-hardware-callback.log'));
setScanimage('harkins');
scanimage;
assert(isprop(hSI.hStackManager,'wpMosaicFixedZSupported'), ...
    'The active ScanImage copy is missing the fixed-Z protection hook.');
fprintf('Active StackManager: %s\n',which('scanimage.components.StackManager'));
hSI.hChannels.channelDisplay=3;
hSI.hChannels.channelSave=3;
WP;
