% Prepare the actual Designer button for the user's requested traced test.
traceRoot=fullfile(fileparts(fileparts(mfilename('fullpath'))),'build', ...
    ['hardware-trace-' char(datetime('now','Format','yyyyMMdd-HHmmss'))]);mkdir(traceRoot);
wpMosaicHardwareTrace('configure',fullfile(traceRoot,'checkpoints.jsonl'));
client=wpGetStageClient(hWP);client.waitForFresh(10,@()false);client.assertReady();
traceZ=wpGetTrackedZ(hWP);traceXY=client.Latest.reported_xy_um(:).';traceAnchor=[-11358 -28444];
assert(all(abs(traceXY-traceAnchor)<10000),'Outside authorized XY boundary');
assert(strcmpi(hSI.acqState,'idle')&&~hSI.hFastZ.enable);
setappdata(hWP.UIFigure,'WPDesignMosaicSaveRoot',traceRoot);
editor=wpOpenDesignWorkspace(hWP);configure=getappdata(editor,'SetMosaicSettings');
configure([traceAnchor-[800 600] traceAnchor+[800 600]],[traceZ traceZ 1.3 10 0 5]);
wpMosaicHardwareTrace('prepared',struct('anchor',traceAnchor,'currentXY',traceXY, ...
    'fixedZ',traceZ,'pmts',hSI.hPmts.powersOn,'channelDisplay',hSI.hChannels.channelDisplay,'channelSave',hSI.hChannels.channelSave));
fprintf('LIVE TRACE READY: %s; Z fixed at %.3f um. Click Grab mosaic in Designer.\n',traceRoot,traceZ);
