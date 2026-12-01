function testDesignCapture()
% Reproduce Capture layer's metadata pipeline without a stage or laser.
    folder=tempname;mkdir(folder);cleanup=onCleanup(@()rmdir(folder,'s'));
    si=XYMetadataTestSI(folder);
    md=struct('xyz_um',[8000 -9000 125],'fov_um',[300 300], ...
        'zoom_factor',2,'design_single_plane',true);
    out=grab_and_save_with_metadata('HSI',si,'Metadata',struct('design_single_plane',true), ...
        'PositionMetadata',md,'IncludeDepthMetadata',false);
    assert(isequal(out.metadata.fov_um,[300 300]),'Capture dropped calibrated FOV');
    assert(isequal(out.metadata.xyz_um,md.xyz_um));
    win=uifigure('Visible','off');windowCleanup=onCleanup(@()delete(win));app=struct('UIFigure',win);
    assert(wpDesignAcceptCapture(app,out)==1);
    scene=getappdata(win,'WPDesignScene');assert(numel(scene.Tiles)==1);
    assert(isequal(scene.Tiles{1}.FOV,md.fov_um)&&scene.ViewZ==125);
    app.hSI=si;si.hScan2D.logFilePath='';si.hScan2D.logFileStem='';
    si.hScan2D.logFileCounter=17;si.hChannels.loggingEnable=false;
    automatic=wpCaptureDesignLayer(app,md,folder);
    assert(isfile(automatic.files{1})&&startsWith(automatic.fileStem,'design-layer-'));
    assert(wpDesignAcceptCapture(app,automatic)==1);
    assert(isempty(si.hScan2D.logFilePath)&&isempty(si.hScan2D.logFileStem));
    assert(si.hScan2D.logFileCounter==17&&~si.hChannels.loggingEnable);
    assert(~getappdata(win,'WPStageScanActive'));
    si.Fail=true;expect(@()wpCaptureDesignLayer(app,md,folder),'Test:Grab');si.Fail=false;
    assert(isempty(si.hScan2D.logFilePath)&&isempty(si.hScan2D.logFileStem)&&~si.hChannels.loggingEnable);
    assert(si.hScan2D.logFileCounter==17&&~getappdata(win,'WPStageScanActive'));
    si.hScan2D.logFilePath=folder;si.hScan2D.logFileStem='original';si.hChannels.loggingEnable=true;
    wpCaptureDesignLayer(app,md);
    assert(strcmp(si.hScan2D.logFilePath,folder)&&strcmp(si.hScan2D.logFileStem,'original'));
    assert(si.hChannels.loggingEnable&&si.hScan2D.logFileCounter==17);
    % Fixed-plane GRABs can have multiple pages even with Z stacking off.
    imwrite(uint16(ones(16)*99),out.files{1},'WriteMode','append');
    before=numel(scene.Tiles);assert(wpDesignAcceptCapture(app,out)==1&&numel(scene.Tiles)==before);
    assert(scene.Tiles{1}.Data(1)==1,'Expected first saved channel/frame');
    info=imfinfo(out.files{1});assert(contains(info(1).ImageDescription,'fov_um'));
    % Unknown stacks and incomplete metadata must no longer vanish silently.
    bad=out;bad.metadata=rmfield(bad.metadata,'fov_um');
    expect(@()wpDesignAcceptCapture(app,bad),'WPDesign:CaptureMetadata');
    bad=out;bad.metadata=rmfield(bad.metadata,'design_single_plane');
    expect(@()wpDesignAcceptCapture(app,bad),'WPDesign:CapturePlanes');
    fprintf('PASS: capture FOV propagation, image insertion, fixed-Z multipage display, explicit import errors\n');
end
function expect(action,id)
    try,action();catch ME,assert(strcmp(ME.identifier,id),'Unexpected error: %s',ME.message);return;end
    error('Test:Expected','Expected %s',id);
end
