function testMosaicCallbackLifetime(count,port)
% No TCP, controller, NI tasks or real ScanImage. Exercise repeated lifetimes.
    if nargin<1,count=100;end
    app=StageTestApp;guard=onCleanup(@()delete(app));app.hSI=ChannelTestSI;
    if nargin<2
        client=MosaicMemoryStageClient;
    else
        client=WPStageClient('127.0.0.1',port);client.waitForFresh(10,@()false);
        assert(strcmp(client.Latest.config.serial,'SIMULATOR'),'Refusing real stage');
    end
    setappdata(app.UIFigure,'WPStageClient',client);clientGuard=onCleanup(@()delete(client));
    root=fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'build','callback-lifetime');
    plan=wpBuildDesignMosaicPlan([-800 -600 800 600],[10 10],1.3,.1,0,5);plan.Config.PreserveZ=true;
    mosaic=wpBuildChannelMosaic(plan,1.3,.1,false,5);expectedTiles=size(mosaic.XY,1);
    moves=app.hSI.hMotors.MoveCalls;
    probing=false;
    for run=1:count
        probed=false;
        plan.Config.RunId=sprintf('repeat-%04d',run);
        manifest=wpRunChannelMosaic(app,plan,'memory',@()probing,@checkReentry,false,root);
        assert(probed);
        assert(strcmp(manifest.status,'completed')&&numel(manifest.captures)==expectedTiles);
        assert(app.hSI.hMotors.MoveCalls==moves);
        if mod(run,10)==0,fprintf('Completed %d/%d callback lifetime runs\n',run,count);end
    end
    assert(app.hSI.GrabCalls==count);
    fprintf('PASS: %d repeated mosaics, no network or hardware, no Z calls\n',count);

    function checkReentry(progress)
        if probed||progress.layer==0||isfield(progress,'capture'),return;end
        probed=true;
        probing=true;
        assert(~wpMosaicContinuation('pump',app.hSI.hStackManager), ...
            'A nested service call must leave cancellation and continuation to the outer call.');
        probing=false;
    end
end
