function testFixedZMosaic(port)
    app=StageTestApp;guard=onCleanup(@()delete(app));app.hSI=ChannelTestSI;
    wpInitializeStageClient(app,port);client=wpGetStageClient(app);client.waitForFresh(10,@()false);
    assert(strcmp(client.Latest.config.serial,'SIMULATOR'),'Refusing real hardware');
    p=client.Latest.reported_xy_um(:).';z=wpGetTrackedZ(app);
    plan=wpBuildDesignMosaicPlan([p-[800 600] p+[800 600]],[z z],1.3,.1,0,5);plan.Config.PreserveZ=true;
    moveCount=app.hSI.hMotors.MoveCalls;
    root=fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'build','fixed-z-simulation');
    manifest=wpRunChannelMosaic(app,plan,'fixed-z',@()false,@(~)[],false,root);
    assert(strcmp(manifest.status,'completed')&&app.hSI.GrabCalls==1&&numel(manifest.captures)>1);
    assert(app.hSI.hMotors.MoveCalls==moveCount,'Fixed-Z mosaic issued a motor movement');
    fprintf('PASS: simulated fixed-Z mosaic, %d tiles, one GRAB, ZERO Z motor calls\n',numel(manifest.captures));
end
