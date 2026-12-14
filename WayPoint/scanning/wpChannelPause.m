function wpChannelPause(app,cancelled,asyncZ,stateChanged)
% Called at blanked finite-waveform or native slice boundaries.
    if nargin<3,asyncZ=false;end
    if nargin<4,stateChanged=@(~)[];end
    drawnow;
    if cancelled() || app.isCancelled,error('WPChannel:Cancelled','Channel workflow cancelled.');end
    if ~app.isPaused,return;end
    beam=app.hSI.hScan2D.hBeams{1};beam.setPowerFraction(0);
    client=wpGetStageClient(app);client.waitForFresh(10,cancelled);client.assertReady();
    xy=client.Latest.reported_xy_um;z=wpGetTrackedZ(app);
    zoom=double(app.hSI.hRoiManager.scanZoomFactor);
    wpSetChannelPaused(app,true);
    stateChanged('Paused');
    while app.isPaused
        if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled while paused.');end
        client.waitForFresh(10,cancelled);
        pause(.05);
    end
    wpSetChannelPaused(app,false);
    stateChanged('Resuming');
    if cancelled()||app.isCancelled,error('WPChannel:Cancelled','Cancelled while paused.');end
    wpAssertStageAt(app,xy);
    if abs(double(app.hSI.hRoiManager.scanZoomFactor)-zoom)>1e-8
        error('WPChannel:ResumeChanged','Zoom changed while paused; workflow stopped.');
    end
    if abs(wpGetTrackedZ(app)-z)>.1
        fprintf('[WP channel] Restoring zeroed sample Z to %g um after pause.\n',z);
        wpMoveTrackedZ(app,z,asyncZ);
    end
    stateChanged('Running');
end
