function testChannelRecovery()
    app=StageTestApp();guard=onCleanup(@()delete(app));
    client=ChannelRecoveryClient();setappdata(app.UIFigure,'WPStageClient',client);
    [state,id]=wpMoveStageRecover(app,[10 20],@()false);
    assert(client.Attempts==2&&client.Stops==1&&strcmp(id,'recovered-absolute'));
    assert(isequal(state.reported_xy_um,[10 20]));
    client=ChannelRecoveryClient();client.Failure='WPStage:Limit';setappdata(app.UIFigure,'WPStageClient',client);
    try wpMoveStageRecover(app,[10 20],@()false);error('Test:Missing','Limit was retried');
    catch ME,assert(strcmp(ME.identifier,'WPStage:Limit'));end
    assert(client.Attempts==1&&client.Stops==0);
    disp('PASS: fresh-state absolute positioning recovery; hardware limit does not retry');
end
