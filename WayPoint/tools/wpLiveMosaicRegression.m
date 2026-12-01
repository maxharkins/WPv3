function report=wpLiveMosaicRegression(app,count)
% Authorized real-hardware regression: repeated Designer grabs, ZERO Z moves.
    if nargin<2,count=8;end
    si=app.hSI;client=wpGetStageClient(app);client.waitForFresh(10,@()false);client.assertReady();
    assert(strcmpi(si.acqState,'idle')&&~app.isPaused&&~app.isCancelled);
    assert(~si.hFastZ.enable,'FastZ must be disabled for the no-Z test');
    initialPmtPower=si.hPmts.powersOn;
    assert(isempty(si.hStackManager.enablePMTZs),'Disable automatic Z-dependent PMT switching before this fixed-Z test');
    assert(isequal(si.hChannels.channelSave,3)&&isequal(si.hChannels.channelDisplay,3));
    assert(isprop(si.hStackManager,'wpMosaicFixedZSupported'),'Fixed-Z hook is required');
    anchor=[-11358 -28444];initialXY=client.Latest.reported_xy_um(:).';initialZ=wpGetTrackedZ(app);
    assert(all(abs(initialXY-anchor)<10000),'Outside the original authorized XY boundary');
    root=fullfile(fileparts(fileparts(mfilename('fullpath'))),'build', ...
        ['live-callback-' char(datetime('now','Format','yyyyMMdd-HHmmss'))]);mkdir(root);
    setappdata(app.UIFigure,'WPDesignMosaicSaveRoot',root);
    region=[anchor-[800 600] anchor+[800 600]];
    editor=wpOpenDesignWorkspace(app);configure=getappdata(editor,'SetMosaicSettings');
    configure(region,[initialZ initialZ 1.3 10 0 5]);
    button=findobj(editor,'Tag','DesignGrabMosaic');
    report=struct('status','running','requestedRuns',count,'completedRuns',0, ...
        'anchorXY_um',anchor,'initialXY_um',initialXY,'unchangedZ_um',initialZ, ...
        'initialPmtPower',initialPmtPower,'root',root,'runs',{{}});
    writeReport();
    for run=1:count
        fprintf('LIVE HARDWARE RUN %d/%d: six tiles, power 0%%, Z locked at %.3f um\n',run,count,initialZ);
        report.activeRun=run;writeReport();
        button.ButtonPushedFcn(button,[]);
        assert(strcmpi(si.acqState,'idle')&&~getappdata(app.UIFigure,'WPStageScanActive'),'Acquisition did not finish cleanly');
        files=dir(fullfile(root,'log','*-mosaic.mat'));assert(numel(files)==run,'Expected one native run manifest per button click');
        [~,latest]=max([files.datenum]);value=load(fullfile(files(latest).folder,files(latest).name),'manifest');
        m=value.manifest;assert(strcmp(m.status,'completed')&&numel(m.captures)==6&&numel(m.nativeRuns)==1);
        for tile=1:6
            c=m.captures{tile};assert(size(c.pageIndex,1)==1&&c.pageIndex(1,1)==tile);
            assert(all(abs(c.metadata.xyz_um(1:2)-anchor)<10000));
            assert(abs(c.metadata.xyz_um(3)-initialZ)<=.01,'Captured Z changed');
        end
        z=wpGetTrackedZ(app);assert(abs(z-initialZ)<=.01,'Z changed');
        client.waitForFresh(10,@()false);xy=client.Latest.reported_xy_um(:).';
        assert(all(abs(xy-anchor)<10000)&&isequal(si.hPmts.powersOn,initialPmtPower));
        assert(isequal(si.hChannels.channelSave,3)&&isequal(si.hChannels.channelDisplay,3));
        report.completedRuns=run;report.runs{run}=struct('manifest',fullfile(files(latest).folder,files(latest).name), ...
            'tiles',6,'nativeGrabs',1,'finalXY_um',xy,'Z_um',z);writeReport();
        fprintf('PASS LIVE RUN %d: 6 tiles, 1 GRAB, Z %.3f unchanged; XY [%g %g]\n',run,z,xy);
        drawnow;pause(.5);
    end
    report.status='completed';writeReport();
    fprintf('PASS LIVE HARDWARE REGRESSION: %d completed real Designer mosaics, Z unchanged, channel 3 only, PMT settings preserved.\n',count);
    function writeReport()
        file=fullfile(root,'report.json');fid=fopen(file,'w');assert(fid>=0);guard=onCleanup(@()fclose(fid));
        fprintf(fid,'%s',jsonencode(report));
    end
end
