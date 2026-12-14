function testChannelPause(port)
    app=StageTestApp();guard=onCleanup(@()delete(app));app.hSI=ChannelTestSI();
    wpInitializeStageClient(app,port);client=wpGetStageClient(app);
    deadline=tic;while ~client.isFresh()&&toc(deadline)<8,client.serviceTick('maintenance');pause(.05);end
    assert(strcmp(client.Latest.config.serial,'SIMULATOR'),'Simulator required');
    drawnow;pause(.2); % Finish initial graphics callbacks before timing the hold.
    app.hSI.hScan2D.hBeams{1}.setPowerFraction(.5);
    app.isPaused=true;t=timer('StartDelay',1,'TimerFcn',@(~,~)wpSetChannelPaused(app,false));
    states={};
    cleanup=onCleanup(@()dispose(t));started=tic;start(t);wpChannelPause(app,@()false,false,@recordState);
    assert(toc(started)>=.25&&app.hSI.hScan2D.hBeams{1}.powerFraction==0);
    assert(isequal(states,{'Paused','Resuming','Running'}),'Pause notifications did not follow blanking and resume checks');
    dispose(t);app.isPaused=true;app.isCancelled=false;
    expectedZ=wpGetTrackedZ(app);app.hSI.hMotors.LastAsync=[];
    t=timer('StartDelay',.3,'TimerFcn',@(~,~)moveZAndResume());start(t);
    wpChannelPause(app,@()false);dispose(t);
    assert(abs(wpGetTrackedZ(app)-expectedZ)<.1);
    assert(isequal(app.hSI.hMotors.LastAsync,false),'Z restore must be blocking');
    assert(app.hSI.hScan2D.hBeams{1}.powerFraction==0);
    app.isPaused=true;
    t=timer('StartDelay',.3,'TimerFcn',@(~,~)cancel());start(t);
    try wpChannelPause(app,@()false);error('Test:Missing','Pause ignored cancellation');
    catch ME,assert(strcmp(ME.identifier,'WPChannel:Cancelled'));end
    dispose(t);app.isCancelled=false;wpSetChannelPaused(app,false);
    disp('PASS: pause blanks, resume restores manually changed sample Z with blocking confirmation, cancellation exits');
    function cancel(),app.isCancelled=true;end
    function recordState(state),states{end+1}=state;end
    function moveZAndResume()
        app.hSI.hMotors.samplePosition(3)=expectedZ+12;
        wpSetChannelPaused(app,false);
    end
end
function dispose(t)
    if isvalid(t),stop(t);delete(t);end
end
