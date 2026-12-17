function testMosaicSaving()
% Real native stack TIFFs, unchanged SI settings, automatic logging and XY/Z provenance.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    app=StageIntegrationTestApp(); guard=onCleanup(@()cleanupApp(app)); %#ok<NASGU>
    si=MosaicSaveTestSI(); app.hSI=si;
    app.Stage=struct('SessionID','test','CoordinateReferenceID','ref', ...
        'ZeroOffset',[10 20],'SettingsRevision',1,'ControlGeneration',1, ...
        'Position',[11 22],'SequenceNumber',5);
    app.Config=struct('ObjectiveId','olympus-10x-030','Imaging',struct('Zoom',1.3), ...
        'Scanning',struct('StartZStack','Deep','OpenLoopMotion',false));
    output=tempname; mkdir(output);
    day=wpEnsureDailyExperimentFolder('ExperimentsRoot',output,'DateTime',datetime(2026,12,17));
    assert(endsWith(day.subdirs.raw,fullfile('2026','2026-12-17_experiment-name','raw')));
    plan=wpBuildMosaicPlan(app,[0 0 50 50],20,day.subdirs.raw);
    mustFail(@()wpBuildMosaicPlan(app,[0 0 1e9 1e9],20,day.subdirs.raw),'WPMosaic:Size');
    assert(numel(plan.Tiles)==1 && isequal(plan.Tiles.Z,[3 5]));
    original=si.hStackManager; fastZ=si.hFastZ; powers=si.hBeams.powers;
    io=wpMosaicScanImageIO(app,false,plan);
    assert(si.hChannels.loggingEnable && isequal(si.hStackManager,original) && isequal(si.hFastZ,fastZ));
    io.Capture(1,@()[],@()[]);
    path=getappdata(app.UIFigure,'WPLastMosaicManifest'); state=load(path);
    assert(strcmp(state.manifest.Status,'running') && numel(state.manifest.Captures)==1);
    capture=state.manifest.Captures{1}; info=imfinfo(capture.files{1});
    assert(numel(info)==4 && size(capture.pageIndex,1)==4);
    assert(isequal(capture.pageIndex(:,2)',[1 1 2 2]));
    assert(strcmp(fileparts(capture.files{1}),day.subdirs.raw));
    for k=1:4
        assert(contains(info(k).ImageDescription,'acquisitionNumbers ='));
        token=regexp(info(k).ImageDescription,'CustomMetadataJSON:(.*)','tokens','once'); md=jsondecode(token{1});
        expected=3+2*(k>2);
        assert(isequal(md.xyz_um(:)',[1 2 expected]) && ~md.z_verified_by_readback);
        assert(md.tile_index==1 && md.z_index==ceil(k/2) && isequal(md.channels(:)',[1 2]));
        assert(isequal(md.imaging_power_pct(:)',powers));
    end
    assert(isequal(imread(capture.files{1},2),uint16([5 6;7 8])));
    result=io.Finish('completed',''); assert(numel(result.Captures)==1);
    io.Close(); io.Close();
    assert(isequal(si.hStackManager,original) && isequal(si.hFastZ,fastZ) && isequal(si.hBeams.powers,powers));
    assert(si.hRoiManager.scanZoomFactor==1.3 && si.hChannels.loggingEnable);
    assert(strcmp(si.hScan2D.logFilePath,day.subdirs.raw));
    assert(si.Power==0 && si.Grabs==1);
    % Runs share the experiment raw directory but have distinct names/manifests.
    plan.Tiles(2)=plan.Tiles(1);
    io=wpMosaicScanImageIO(app,true,plan); io.Capture(1,@()[],@()[]);
    newPath=getappdata(app.UIFigure,'WPLastMosaicManifest'); assert(~strcmp(path,newPath));
    out=getappdata(app.UIFigure,'WPLastMosaicCapture');
    assert(~out.metadata.xy_verified_by_readback && isequal(out.planeMetadata{1}.xyz_um,[plan.Tiles(1).XY 3]));
    assert(~strcmp(out.files{1},capture.files{1}));
    si.Fail=true; mustFail(@()io.Capture(2,@()[],@()[]),'Test:Grab');
    io.Finish('failed','Synthetic grab failure'); io.Close(); si.Fail=false;
    state=load(newPath); assert(strcmp(state.manifest.Status,'failed') && numel(state.manifest.Captures)==1);
    si.StayActive=true; io=wpMosaicScanImageIO(app,false,plan);
    mustFail(@()io.Capture(1,@cancelWhileActive,@()[]),'WPStage:Cancelled');
    io.Finish('cancelled','Test cancellation'); io.Close();
    assert(si.AbortCount==1 && strcmp(si.acqState,'idle') && si.hChannels.loggingEnable);
    assert(isequal(si.hStackManager,original) && isequal(si.hBeams.powers,powers));
    fprintf('PASS: native ScanImage settings preserved, automatic experiment logging, multipage XYZ and cancellation\n');
    function cancelWhileActive()
        if ~strcmp(si.acqState,'idle'), error('WPStage:Cancelled','Test cancellation'); end
    end
end
function cleanupApp(app)
    app.Stage=[]; delete(app);
end
function mustFail(callback,id)
    try, callback(); catch err, assert(strcmp(err.identifier,id),'Unexpected: %s',getReport(err)); return; end
    error('Test:MissingError','Expected %s',id);
end
