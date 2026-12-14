function results=wpRunOfflineRegression()
% Hardware-free regression suite. Run in a separate MATLAB batch process.
% Intentionally excludes simulator/TCP tests and instrument startup scripts.
    root=fileparts(fileparts(mfilename('fullpath')));
    oldPath=path; oldFolder=pwd;
    guard=onCleanup(@()restoreSession(oldPath,oldFolder));
    folders={'app/helpers','calibration','deprecated','geometry','imaging', ...
        'logging','models','mosaics','movement','planning','plotting','scanning', ...
        'stage-service/matlab-tests'};
    for k=1:numel(folders), addpath(genpath(fullfile(root,folders{k}))); end
    cd(root);
    if ~isfolder(fullfile(root,'build')), mkdir(fullfile(root,'build')); end
    tests={@testMinimumScanPath,@testContinuousAllStrokes,@testContinuousFill,@testFastWaveformPreparation,@testSavedScanpath,@testSavedScanpathUI,@testChannelPlanner,@testChannelZReference,@testDesignCapture, ...
        @testXYCaptureNoDepth,@testMosaicMoveReady,@testStageReadbackTarget,@testMosaicImagePlacement, ...
        @testNativeMosaicContinuation,@testStageImageCalibration, ...
        @testRotateImportPreview,@testLayFlatImport,@testDesignContours, ...
        @testObjectiveCalibration,@testObjectiveSettings,@testPythonMeshBridge,@testDiskBackedScan,@testDesignMeshVolume,@testDesignMeshUI, ...
        @testAblationRunIndicators,@testRunViewRefresh, ...
        @testDesignWorkspace,@testCircleFillStroke,@testDesignMosaic, ...
        @testMeshTileClipping,@testAdaptiveStageCoverage,@testMeshOverlapExposure,@testMeshStageIntervals, ...
        @testMeshPlanningPerformance,@testPolygonRasterSweep,@testPolygonRasterConnections, ...
        @()testMosaicCallbackLifetime(3), ...
        @()testMosaicDesignerLifetime(2),@testLineScanResume};
    names=cellfun(@func2str,tests,'UniformOutput',false).';
    passed=false(numel(tests),1); seconds=zeros(numel(tests),1);
    for k=1:numel(tests)
        fprintf('\n[%d/%d] %s\n',k,numel(tests),names{k});
        started=tic;
        try
            tests{k}(); passed(k)=true;
        catch err
            fprintf(2,'%s\n',getReport(err,'extended','hyperlinks','off'));
        end
        seconds(k)=toc(started);
    end
    results=table(names,passed,seconds,'VariableNames',{'Test','Passed','Seconds'});
    disp(results);
    if any(~passed)
        error('WPTest:OfflineRegression','%d of %d offline tests failed.',nnz(~passed),numel(tests));
    end
    fprintf('PASS: all %d offline regressions\n',numel(tests));
end

function restoreSession(oldPath,oldFolder)
    path(oldPath); cd(oldFolder);
end
