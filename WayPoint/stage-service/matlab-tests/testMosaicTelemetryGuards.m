function testMosaicTelemetryGuards()
% Preserve measured positions and recover stale data without acquisition replay.
    modes={'fresh','before_position','stale','timeout','recovery_session','recovery_position','session','position','cancel'};
    expected={'','','','WPStage:Stale','','','','','WPStage:Cancelled'};
    for k=1:numel(modes)
        app=StageTestApp;cleanup=onCleanup(@()delete(app)); %#ok<NASGU>
        app.hSI=ChannelTestSI;client=MosaicTelemetryStageClient;
        client.RecoveryMode=modes{k};cancelled=false;offsetApplied=false;
        setappdata(app.UIFigure,'WPStageClient',client);
        app.hSI.SliceDoneFcn=@staleAfterSlice;
        app.hSI.BeforeSnapshotFcn=@beforeSnapshot;
        plan=wpBuildDesignMosaicPlan([-400 -300 400 300],[10 10],1.3,.1,0,5);
        plan.Config.PreserveZ=true;
        root=fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'build','mosaic-telemetry-guards');
        caught='';
        try
            manifest=wpRunChannelMosaic(app,plan,modes{k},@isCancelled,@(~)[],false,root);
            assert(strcmp(manifest.status,'completed')&&numel(manifest.captures)>1);
            md=manifest.captures{1}.planeMetadata{1};
            if strcmp(modes{k},'before_position')
                assert(isequal(md.xyz_um(1:2),md.requested_xyz_um(1:2)+[10 0]));
            else
                assert(isequal(md.xyz_um(1:2),md.requested_xyz_um(1:2)));
            end
            if ismember(modes{k},{'recovery_session','session'})
                assert(md.stage_session_changed_during_slice);
            elseif ismember(modes{k},{'recovery_position','position'})
                assert(md.stage_position_changed_during_slice);
                assert(any(abs(md.stage_post_slice_xy_um-md.xyz_um(1:2))>2));
            end
        catch ME
            caught=ME.identifier;
        end
        assert(strcmp(caught,expected{k}),'Unexpected result for %s: %s',modes{k},caught);
        assert(app.hSI.GrabCalls==1,'Telemetry refresh restarted acquisition');
        if ismember(modes{k},{'stale','timeout','recovery_session','recovery_position'})
            assert(client.RecoveryCalls>0,'Post-slice check did not attempt telemetry recovery');
            assert(client.RecoveryTimeout==30,'Telemetry retry timeout is not 30 seconds');
        else
            assert(client.RecoveryCalls==0,'Unexpected telemetry recovery');
        end
        if ~isempty(expected{k})
            assert(client.Counter==1,'Fault sent a move to the next tile');
        end
        clear cleanup;
    end
    fprintf('PASS: stale recovery, measured position provenance, timeout and cancellation; no acquisition replay\n');
    function staleAfterSlice()
        switch client.RecoveryMode
            case {'stale','timeout','recovery_session','recovery_position'},client.Stale=true;
            case 'session',client.Latest.session='replacement-controller';
            case 'position',client.Latest.reported_xy_um=client.Latest.reported_xy_um+[10 0];
            case 'cancel',cancelled=true;
        end
    end
    function tf=isCancelled(),tf=cancelled;end
    function beforeSnapshot()
        if strcmp(client.RecoveryMode,'before_position')&&~offsetApplied
            client.Latest.reported_xy_um=client.Latest.reported_xy_um+[10 0];
            offsetApplied=true;
        end
    end
end
