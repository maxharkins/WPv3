function testSimulatedScanUI(buildDir,stagePort)
% Exercise actual WayPoint buttons against the two native simulator processes.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(genpath(root));
    app=wpStartSimulated(buildDir,stagePort,400);
    cleanup=onCleanup(@()delete(app)); %#ok<NASGU>
    app.UIFigure.Visible='off';
    waitFor(@()all(isfinite(wpReadStagePosition(app))));

    source=WPScene.createObject('image','Simulated scan');
    source.Data=true(5,5);
    source.FOV=[30 20];
    source.XYZ=[10 20 6];
    source.ScanSettings.scan_hatch_spacing_um=.75;
    app.hScene=WPScene(source);
    refreshObjectList(app,1);
    press(app.SliceButton);
    waitFor(@()strcmp(app.StartScanButton.Enable,'on'));
    tile=app.hScanPlan.Tiles(1);

    pauseButton=findall(app.UIFigure,'Tag','WPSimPause');
    resumeButton=findall(app.UIFigure,'Tag','WPSimResume');
    press(app.StartScanButton);
    waitFor(@()contains(app.ScanStatusLabel.Text,'Running layer'));
    press(pauseButton);
    waitFor(@()contains(app.ScanStatusLabel.Text,'Paused at layer'));

    stage=java.net.Socket('127.0.0.1',int32(stagePort));
    stageCleanup=onCleanup(@()stage.close()); %#ok<NASGU>
    stage.setSoTimeout(int32(1000));
    output=stage.getOutputStream();
    line=int8(sprintf('JOG 1 2 3\n'));
    output.write(line,int32(0),int32(numel(line)));
    output.flush();
    reader=java.io.BufferedReader(java.io.InputStreamReader(stage.getInputStream()));
    assert(strcmp(char(reader.readLine()),'OK'));
    waitFor(@()isequal(wpReadStagePosition(app),[1 2 3]));

    press(resumeButton);
    waitFor(@()contains(app.ScanStatusLabel.Text,'Running layer'));
    waitFor(@()norm(wpReadStagePosition(app)-[tile.XY tile.Z(1)])<1e-6);
    waitFor(@()contains(app.ScanStatusLabel.Text,'Completed'));
    waitFor(@()strcmp(app.StartScanButton.Enable,'on'));

    press(app.StartScanButton);
    waitFor(@()contains(app.ScanStatusLabel.Text,'Running layer'));
    press(app.CancelScanButton);
    waitFor(@()contains(app.ScanStatusLabel.Text,'Cancelled'));
    assert(strcmp(resumeButton.Enable,'off'));
    fprintf('testSimulatedScanUI passed\n');

    function waitFor(predicate)
        started=tic;
        while ~predicate()
            drawnow;
            pause(.02);
            if toc(started)>20
                error('WPTest:SimulationTimeout','Timed out. %s | %s | %s', ...
                    app.ScanStatusLabel.Text,app.StagePositionLabel.Text,app.StagePositionLabel.Tooltip);
            end
        end
    end
end

function press(button)
    assert(strcmp(button.Enable,'on'),'Button %s is disabled.',button.Text);
    callback=button.ButtonPushedFcn;
    callback(button,[]);
end
