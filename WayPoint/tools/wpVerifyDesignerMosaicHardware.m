% Read-only verification of the completed actual Designer button acquisition.
assert(strcmpi(hSI.acqState,'idle'));
assert(isequal(hSI.hChannels.channelDisplay,3)&&isequal(hSI.hChannels.channelSave,3));
assert(all(~hSI.hPmts.powersOn),'PMTs changed');
z=wpGetTrackedZ(hWP);assert(abs(z-53.3)<=.01,'Z changed');
client=wpGetStageClient(hWP);client.waitForFresh(10,@()false);
xy=client.Latest.reported_xy_um(:).';assert(all(abs(xy-[-11358 -28444])<10000));
context=wpEnsureDailyExperimentFolder('Create',false);
files=dir(fullfile(context.dayDir,'log','design-mosaic-*-capture-*-mosaic.mat'));
assert(~isempty(files));[~,latest]=max([files.datenum]);
value=load(fullfile(files(latest).folder,files(latest).name),'manifest');manifest=value.manifest;
assert(strcmp(manifest.status,'completed')&&numel(manifest.captures)==6&&numel(manifest.nativeRuns)==1);
for tile=1:6
    capture=manifest.captures{tile};assert(size(capture.pageIndex,1)==1&&capture.pageIndex(1,1)==tile);
    assert(abs(capture.metadata.xyz_um(3)-53.3)<=.01);
    assert(all(abs(capture.metadata.xyz_um(1:2)-[-11358 -28444])<10000));
end
scene=getappdata(hWP.UIFigure,'WPDesignScene');assert(numel(scene.Tiles)==12);
report=struct('status','completed','uiButtonTested',true,'tileCount',6,'nativeGrabCount',1, ...
    'anchorXY_um',[-11358 -28444],'finalXY_um',xy,'unchangedZ_um',z, ...
    'channelDisplay',hSI.hChannels.channelDisplay,'channelSave',hSI.hChannels.channelSave, ...
    'pmtsOff',all(~hSI.hPmts.powersOn),'manifest',manifest);
mosaicRoot=fileparts(fileparts(mfilename('fullpath')));
save(fullfile(mosaicRoot,'build','hardware-mosaic','ui-grab-report.mat'),'report');
testFixedZMosaic(49329); % Regression now uses real-style per-slice frame counters.
fprintf('VERIFIED DESIGNER BUTTON: 6 tiles, 1 GRAB, 12 canvas layers; Z %.3f unchanged, XY [%g %g], channel 3 only, PMTs OFF.\n',z,xy);
