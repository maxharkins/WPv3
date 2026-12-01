function report=wpTestDesignerMosaicHardware(app)
% Explicitly authorized hardware smoke test: tiny XY mosaic, NO Z commands.
    si=app.hSI;client=wpGetStageClient(app);
    assert(strcmpi(si.acqState,'idle'),'ScanImage must be idle');
    assert(~app.isPaused&&~app.isCancelled,'Clear pause/cancel before testing');
    assert(~si.hFastZ.enable,'FastZ must already be disabled for the no-Z test');
    assert(isprop(si.hStackManager,'wpMosaicFixedZSupported'),'Restart with the fixed-Z hook first');
    assert(all(~si.hPmts.powersOn),'PMTs must remain OFF for this test');
    assert(isequal(si.hChannels.channelSave,3)&&isequal(si.hChannels.channelDisplay,3),'Enable only channel 3 display/save');
    client.waitForFresh(10,@()false);client.assertReady();
    anchor=client.Latest.reported_xy_um(:).';z=wpGetTrackedZ(app);
    report=struct('anchorXY_um',anchor,'unchangedZ_um',z,'limit_um',10000,'status','preparing');
    root=fullfile(fileparts(fileparts(mfilename('fullpath'))),'build','hardware-mosaic');
    if ~isfolder(root),mkdir(root);end
    file=fullfile(root,['test-' char(datetime('now','Format','yyyyMMdd-HHmmss-SSS')) '.mat']);
    save(file,'report');fprintf('NO-Z MOSAIC TEST: XY [%g %g] um, Z %g um; maximum travel 10000 um per axis.\n',anchor,z);
    % About six XY volumes at zoom 1.3, all within 0.5 mm of this anchor.
    region=[anchor-[800 600] anchor+[800 600]];
    plan=wpBuildDesignMosaicPlan(region,[z z],1.3,.1,0,5);plan.Config.PreserveZ=true;
    mosaic=wpBuildChannelMosaic(plan,1.3,.1,false,5);
    assert(all(abs(mosaic.XY-anchor)<10000,'all'),'Planned move exceeds user boundary');
    editor=wpOpenDesignWorkspace(app);setSettings=getappdata(editor,'SetMosaicSettings');setSettings(region,[z z 1.3 10 0 5]);
    before=numel(getappdata(app.UIFigure,'WPDesignScene').Tiles);
    try
        manifest=wpRunChannelMosaic(app,plan,'hardware-test',@cancelled,@progress,false,root);
        assert(strcmp(manifest.status,'completed')&&numel(manifest.nativeRuns)==1);
        assert(numel(manifest.captures)==size(mosaic.XY,1));
        for k=1:numel(manifest.captures)
            capture=manifest.captures{k};md=capture.metadata;
            assert(all(abs(md.xyz_um(1:2)-anchor)<10000)&&abs(md.xyz_um(3)-z)<=.1);
            assert(wpDesignAcceptCapture(app,capture,'hardware-test')==1);
        end
        after=numel(getappdata(app.UIFigure,'WPDesignScene').Tiles);
        assert(after-before==size(mosaic.XY,1),'Not every mosaic tile entered Designer');
        assert(abs(wpGetTrackedZ(app)-z)<=.1,'Z changed during test');
        report.status='completed';report.tileCount=numel(manifest.captures);report.manifest=manifest;
        report.finalXY_um=client.Latest.reported_xy_um(:).';report.finalZ_um=wpGetTrackedZ(app);
        save(file,'report');fprintf('PASS: %d XY tiles, one native GRAB, zero requested Z motion, Z remained %g um.\n',report.tileCount,z);
    catch ME
        report.status='failed';report.error=getReport(ME,'extended','hyperlinks','off');save(file,'report');rethrow(ME);
    end
    function tf=cancelled()
        tf=app.isCancelled;
        if client.isFresh()
            tf=tf||any(abs(client.Latest.reported_xy_um(:).'-anchor)>=10000);
        end
    end
    function progress(r)
        fprintf('Mosaic tile %d/%d, plane %d/%d\n',r.tile,r.tiles,r.layer,r.layers);
    end
end
