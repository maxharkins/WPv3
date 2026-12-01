function testXYCaptureNoDepth()
% Exercises both metadata helpers and actual TIFF output without any hardware.
    folder=tempname;mkdir(folder);
    guard=onCleanup(@()rmdir(folder,'s'));
    si=XYMetadataTestSI(folder);
    cfg=configure_grab_basename(folder,'fixed-plane','HSI',si,'IncludeDepthMetadata',false);
    out=grab_and_save_with_metadata('HSI',si,'Config',cfg,'IncludeDepthMetadata',false);
    assert(si.MotorAccesses==0,'XY metadata accessed motors.');
    assert(~isfield(cfg.metadata,'current_z_um')&&~isfield(out.metadata,'z_um'));
    assert(numel(out.files)==1&&isequal(size(imread(out.files{1})),[16 16]));
    % Existing callers retain depth-metadata behavior unless opting out.
    configure_grab_basename(folder,'normal','HSI',si);
    assert(si.MotorAccesses==1);
    fprintf('testXYCaptureNoDepth passed\n');
end
