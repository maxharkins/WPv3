function testManualImageMetadata()
% No acquisition or hardware: verify manual naming and existing snapshot API.
    folder=tempname;mkdir(folder);folderGuard=onCleanup(@()rmdir(folder,'s'));
    hadApp=evalin('base',"exist('hWP','var')~=0");oldApp=[];
    if hadApp,oldApp=evalin('base','hWP');end
    baseGuard=onCleanup(@()restoreBase(hadApp,oldApp));
    app=StageTestApp();appGuard=onCleanup(@()delete(app));
    app.hSI=ChannelTestSI();app.hSI.hScan2D.logFilePath=folder;
    client=MosaicMemoryStageClient();client.Latest.reported_xy_um=[123 456];
    setappdata(app.UIFigure,'WPStageClient',client);assignin('base','hWP',app);
    si=app.hSI;si.hRoiManager.scanZoomFactor=1.3;
    si.hScan2D.logFileCounter=17;si.hChannels.loggingEnable=false;
    originalStem=si.hScan2D.logFileStem;
    snapshot=saveScanImageMetadata(app,struct('notes','automated'));
    assert(strcmp(si.hScan2D.logFileStem,originalStem));
    assert(si.hScan2D.logFileCounter==17&&~si.hChannels.loggingEnable);
    assert(abs(snapshot.fov_um(1)-820.10716804/1.3)<1e-8);
    md=saveScanImageMetadata('manual notes');
    assert(strcmp(md.notes,'manual notes')&&isequal(md.xyz_um(1:2),[123 456]));
    assert(si.hChannels.loggingEnable&&si.hScan2D.logFileCounter==1);
    assert(strcmp(si.hScan2D.logFileStem,md.log_file_stem));
    assert(isfile(md.metadata_sidecar)&&~isfile(md.expected_tiff));
    disk=jsondecode(fileread(md.metadata_sidecar));
    assert(strcmp(disk.log_file_stem,md.log_file_stem));
    assert(max(abs(disk.fov_um(:)-md.fov_um(:)))<1e-8);
    next=saveScanImageMetadata("next image");
    assert(~strcmp(md.metadata_sidecar,next.metadata_sidecar)&&isfile(md.metadata_sidecar));
    si.acqState='grab';
    try
        saveScanImageMetadata('busy');error('Test:ExpectedError','Busy call succeeded');
    catch ME
        assert(strcmp(ME.identifier,'WPImaging:Busy'));
    end
    assert(si.GrabCalls==0);
    fprintf('Manual image metadata tests passed.\n');
end
function restoreBase(hadApp,oldApp)
    if hadApp,assignin('base','hWP',oldApp);else,evalin('base','clear hWP');end
end
