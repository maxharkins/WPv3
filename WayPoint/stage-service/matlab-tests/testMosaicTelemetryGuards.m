function testMosaicTelemetryGuards()
% Post-slice telemetry checks must fail without recovery or replay.
    modes={'fresh','stale','session','position','cancel'};
    expected={'','WPImaging:XYPosition','WPStage:SessionChanged','WPImaging:XYPosition','WPStage:Cancelled'};
    for k=1:numel(modes)
        app=StageTestApp;cleanup=onCleanup(@()delete(app)); %#ok<NASGU>
        app.hSI=ChannelTestSI;client=MosaicTelemetryStageClient;
        client.RecoveryMode=modes{k};cancelled=false;
        setappdata(app.UIFigure,'WPStageClient',client);
        app.hSI.SliceDoneFcn=@staleAfterSlice;
        plan=wpBuildDesignMosaicPlan([-400 -300 400 300],[10 10],1.3,.1,0,5);
        plan.Config.PreserveZ=true;
        root=fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'build','mosaic-telemetry-guards');
        caught='';
        try
            manifest=wpRunChannelMosaic(app,plan,modes{k},@isCancelled,@(~)[],false,root);
            assert(strcmp(manifest.status,'completed')&&numel(manifest.captures)>1);
        catch ME
            caught=ME.identifier;
        end
        assert(strcmp(caught,expected{k}),'Unexpected result for %s: %s',modes{k},caught);
        assert(app.hSI.GrabCalls==1,'Telemetry refresh restarted acquisition');
        assert(client.RecoveryCalls==0,'Post-slice check attempted telemetry recovery');
        if ~isempty(expected{k})
            assert(client.Counter==1,'Fault sent a move to the next tile');
        end
        clear cleanup;
    end
    fprintf('PASS: immediate stale failure, session/position mismatch and cancellation; no recovery/replay\n');
    function staleAfterSlice()
        switch client.RecoveryMode
            case 'stale',client.Stale=true;
            case 'session',client.Latest.session='replacement-controller';
            case 'position',client.Latest.reported_xy_um=client.Latest.reported_xy_um+[10 0];
            case 'cancel',cancelled=true;
        end
    end
    function tf=isCancelled(),tf=cancelled;end
end
