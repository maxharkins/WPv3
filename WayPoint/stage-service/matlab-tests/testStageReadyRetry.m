function testStageReadyRetry()
    app=StageTestApp();guard=onCleanup(@()delete(app)); %#ok<NASGU>
    client=StageReadyRetryClient();setappdata(app.UIFigure,'WPStageClient',client);
    wpAssertStageAt(app,[10 20]);
    assert(client.Attempts==2 && client.Stops==0);
    client=StageReadyRetryClient();client.Failure='WPStage:Limit';
    setappdata(app.UIFigure,'WPStageClient',client);
    try
        wpAssertStageAt(app,[10 20]);
        error('Test:Missing','Limit failure was not propagated.');
    catch ME
        assert(strcmp(ME.identifier,'WPStage:Limit'));
    end
    assert(client.Attempts==1 && client.Stops==1);
    disp('PASS: stale readiness retries; limit failure stops immediately');
end
