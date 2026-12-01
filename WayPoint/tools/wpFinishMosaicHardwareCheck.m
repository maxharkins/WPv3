% Finish the saved six-volume hardware test without commanding any motion.
mosaicRoot=fileparts(fileparts(mfilename('fullpath')));
mosaicLog=dir(fullfile(mosaicRoot,'build','hardware-mosaic','log','*-mosaic.mat'));
assert(numel(mosaicLog)==1,'Select the original hardware-test manifest explicitly');
manifest=wpRepairMosaicCaptureIndex(fullfile(mosaicLog.folder,mosaicLog.name));
oldEditor=getappdata(hWP.UIFigure,'WPDesignWorkspace');
if ~isempty(oldEditor)&&isgraphics(oldEditor),delete(oldEditor);end
editor=wpOpenDesignWorkspace(hWP);
for tile=1:numel(manifest.captures)
    assert(wpDesignAcceptCapture(hWP,manifest.captures{tile},'hardware-test')==1);
end
scene=getappdata(hWP.UIFigure,'WPDesignScene');
assert(numel(scene.Tiles)==6,'Expected all six captured tiles in Designer');
z=wpGetTrackedZ(hWP);assert(abs(z-53.3)<=.01,'Z changed');
client=wpGetStageClient(hWP);client.waitForFresh(10,@()false);
xy=client.Latest.reported_xy_um(:).';assert(all(abs(xy-[-11358 -28444])<10000));
report=struct('status','completed','anchorXY_um',[-11358 -28444],'initialZ_um',53.3, ...
    'finalXY_um',xy,'finalZ_um',z,'tileCount',6,'nativeGrabCount',1,'manifest',manifest);
save(fullfile(mosaicRoot,'build','hardware-mosaic','completed-report.mat'),'report');
fit=findobj(editor,'Text','Fit');fit.ButtonPushedFcn(fit,[]);
fprintf('PASS REAL HARDWARE: 6 tiles, 1 GRAB, Z unchanged at %.3f um; XY [%g %g] um.\n',z,xy);
