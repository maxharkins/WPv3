function testLineScanResume()
% Exercise the REAL scan loop and UI with fake motors/stage and a temporary
% shadow for the NI waveform adapter. No serial, TCP, NI or real SI access.
    global WPLineScanTestState
    folder=tempname;mkdir(folder);oldPath=path;figures=findall(groot,'Type','figure');
    cleanup=onCleanup(@()finish(folder,oldPath,figures));
    writeMock(folder,'playPreexistingPathSIStyle.m',{
        'function varargout=playPreexistingPathSIStyle(~,~,x,~,varargin)'
        'global WPLineScanTestState'
        's=WPLineScanTestState;s.Calls(end+1)=mean(x)+55;WPLineScanTestState=s;'
        'if numel(s.Calls)==s.FailDuring,error(''Test:Waveform'',''Injected uncertain waveform failure'');end'
        'if numel(s.Calls)==s.DriftAfter,s.Client.Latest.reported_xy_um=s.Client.Latest.reported_xy_um+[3 0];end'
        'if numel(s.Calls)==s.CancelAfter,s.App.isCancelled=true;end'
        'varargout={};'
        'end'});
    writeMock(folder,'wpWriteScanRunArtifacts.m',{
        'function out=wpWriteScanRunArtifacts(~,log)'
        'global WPLineScanTestState'
        'WPLineScanTestState.Logs{end+1}=log;'
        'p=struct(''summaryTxt'',''[mock]'',''metadataJson'',''[mock]'',''layersCsv'',''[mock]'',''scanPathsSnapshot'',''[mock]'');'
        'out=struct(''ok'',true,''paths'',p);'
        'end'});
    addpath(folder,'-begin');clear playPreexistingPathSIStyle wpWriteScanRunArtifacts
    assert(startsWith(which('playPreexistingPathSIStyle'),folder),'Refusing non-mock waveform adapter');
    assert(startsWith(which('wpWriteScanRunArtifacts'),folder),'Refusing real acquisition output');

    % Complete one layer, fail an XY check, use the actual Resume button.
    [app,client]=makeApp();appGuard=onCleanup(@()delete(app));
    reset(app,client);WPLineScanTestState.DriftAfter=1;
    expect(@()startScanMapping(app),'WPStage:PositionChanged');
    cp=getappdata(app.UIFigure,'WPLineScanCheckpoint');
    assert(cp.canResume() && cp.Finished{1}(1) && ~cp.Finished{1}(2));
    runId=cp.RunLog.runId;button=getappdata(app.UIFigure,'WPLineScanResumeButton');
    assert(strcmp(button.Enable,'on'));
    button.ButtonPushedFcn(button,[]);
    assert(strcmp(cp.Status,'completed') && ~cp.canResume());
    assert(isequal(WPLineScanTestState.Calls,[1.5 3.5 5.5 7.5]),'Completed exposure was replayed');
    assert(cp.RunLog.counts.layersCompleted==4 && strcmp(cp.RunLog.runId,runId));
    assert(isequal(client.Moves,[0 0;0 0;300 0]),'Resume did not correct the pending tile');
    assert(isequal(app.hSI.hMotors.LastAsync,false),'Z was not verified synchronously');
    assert(strcmp(button.Enable,'off'));
    clear appGuard;

    % Fail DURING an exposure: keep progress, but never offer automatic replay.
    [app,client]=makeApp();appGuard=onCleanup(@()delete(app));
    reset(app,client);WPLineScanTestState.FailDuring=1;
    expect(@()startScanMapping(app),'Test:Waveform');cp=getappdata(app.UIFigure,'WPLineScanCheckpoint');
    assert(cp.InFlight && strcmp(cp.Status,'blocked') && ~cp.canResume());
    moves=size(client.Moves,1);expect(@()startScanMapping(app,'resume'),'WPScan:ResumeBlocked');
    assert(numel(WPLineScanTestState.Calls)==1 && size(client.Moves,1)==moves);
    assert(strcmp(getappdata(app.UIFigure,'WPLineScanResumeButton').Text,'Resume blocked'));
    clear appGuard;

    % Changed exposure recipe refuses resume before any corrective motion.
    [app,client]=makeApp();appGuard=onCleanup(@()delete(app));
    reset(app,client);WPLineScanTestState.DriftAfter=1;
    expect(@()startScanMapping(app),'WPStage:PositionChanged');
    app.Settings.PixelDwellTime_ms=.004;
    expect(@()startScanMapping(app,'resume'),'WPScan:ResumePlanChanged');
    assert(numel(WPLineScanTestState.Calls)==1 && size(client.Moves,1)==1);
    clear appGuard;

    % A controller session change learned DURING fresh-state recovery must
    % be rejected before issuing a corrective move in an unknown frame.
    [app,client]=makeApp();appGuard=onCleanup(@()delete(app));
    reset(app,client);WPLineScanTestState.DriftAfter=1;
    expect(@()startScanMapping(app),'WPStage:PositionChanged');
    client.ChangeSessionOnFresh=true;
    expect(@()startScanMapping(app,'resume'),'WPScan:ResumePlanChanged');
    assert(numel(WPLineScanTestState.Calls)==1 && size(client.Moves,1)==1);
    clear appGuard;

    % Partial multi-chunk layer: retry only the chunk whose precheck failed.
    for cancel=[false true]
        [app,client]=makeApp();appGuard=onCleanup(@()delete(app));
        s=app.hStacks;s.isMeshScan=false;s.StagePath=[0 0 0];app.aPath.Coordinates=s.StagePath;
        s.ScanPaths={{[1 0;2 0;NaN NaN;3 0;4 0]}};s.ScanMeta={{zeros(5,1)}};s.ArbitraryZs={0};
        reset(app,client);
        if cancel
            WPLineScanTestState.CancelAfter=1;startScanMapping(app);
        else
            WPLineScanTestState.DriftAfter=1;expect(@()startScanMapping(app),'WPStage:PositionChanged');
        end
        cp=getappdata(app.UIFigure,'WPLineScanCheckpoint');
        assert(cp.canResume() && cp.DoneChunks{1}(1)==1 && ~cp.Finished{1}(1));
        startScanMapping(app,'resume');
        assert(isequal(WPLineScanTestState.Calls,[1.5 3.5]) && strcmp(cp.Status,'completed'));
        clear appGuard;
    end
    % Selection plus descending traversal must keep ORIGINAL layer IDs.
    [app,client]=makeApp();appGuard=onCleanup(@()delete(app));
    s=app.hStacks;s.StagePath=[0 0 0];app.aPath.Coordinates=s.StagePath;
    s.ScanPaths={{[1 0;2 0];[3 0;4 0];[5 0;6 0]}};
    s.ScanMeta={{zeros(2,1);zeros(2,1);zeros(2,1)}};s.ArbitraryZs={[20;10;30]};
    app.Settings.ZTraversalMode='descending';
    app.Settings.ZSliceSelection=struct('Enabled',true,'FirstIndex',2,'LastIndex',3);
    reset(app,client);WPLineScanTestState.DriftAfter=1;
    expect(@()startScanMapping(app),'WPStage:PositionChanged');
    cp=getappdata(app.UIFigure,'WPLineScanCheckpoint');
    assert(cp.Finished{1}(3) && ~cp.Finished{1}(1));
    startScanMapping(app,'resume');
    assert(isequal(WPLineScanTestState.Calls,[5.5 1.5]),'Resume confused selected/sorted layer IDs');
    clear appGuard;
    fprintf('PASS: real scan-loop recovery, Resume button, XY correction, no replay, uncertain exposure blocked\n');
end

function [app,client]=makeApp()
    app=LineScanTestApp();app.hSI=LineScanTestSI();
    app.Settings=struct('FOVSize_um',100,'StageSettle_ms',100,'Power_pct',10, ...
        'PixelDwellTime_ms',.002,'BeamWaistDiameter_um',.8,'FramesPerSlice',1,'ZTraversalMode','ascending');
    app.hMask=struct('Position',[0 0 0]);s=Stacks();s.isMeshScan=true;
    s.StagePath=[0 0 0;300 0 0];app.aPath.Coordinates=s.StagePath;
    s.ScanPaths={{[1 0;2 0];[3 0;4 0]};{[5 0;6 0];[7 0;8 0]}};
    s.ScanMeta={{zeros(2,1);zeros(2,1)};{zeros(2,1);zeros(2,1)}};
    s.ArbitraryZs={[0;1];[0;1]};app.hStacks=s;
    client=LineScanMemoryStageClient(app.hSI.hScan2D.hBeams{1});
    setappdata(app.UIFigure,'WPStageClient',client);setupLineScanResumeUI(app);
end

function reset(app,client)
    global WPLineScanTestState
    WPLineScanTestState=struct('App',app,'Client',client,'Calls',[], ...
        'DriftAfter',inf,'FailDuring',inf,'CancelAfter',inf,'Logs',{{}});
end

function expect(action,id)
    caught=false;
    try,action();catch err,caught=strcmp(err.identifier,id);if ~caught,rethrow(err);end;end
    assert(caught,'Expected error %s did not occur',id);
end

function writeMock(folder,name,lines)
    fid=fopen(fullfile(folder,name),'w');guard=onCleanup(@()fclose(fid));
    fprintf(fid,'%s\n',lines{:});
end

function finish(folder,oldPath,figures)
    global WPLineScanTestState
    current=findall(groot,'Type','figure');delete(current(~ismember(current,figures)));
    WPLineScanTestState=[];
    clear playPreexistingPathSIStyle wpWriteScanRunArtifacts
    path(oldPath);
    assert(startsWith(folder,tempdir));
    if isfolder(folder),rmdir(folder,'s');end
end
