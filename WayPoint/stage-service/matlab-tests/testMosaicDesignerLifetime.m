function testMosaicDesignerLifetime(count)
% Repeated actual button callbacks with fake devices and no network/hardware.
    if nargin<1,count=20;end
    app=StageTestApp;guard=onCleanup(@()delete(app));app.hSI=ChannelTestSI;
    client=MosaicMemoryStageClient;client.StaleAtAttempt=2;setappdata(app.UIFigure,'WPStageClient',client);
    root=fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'build','designer-lifetime');
    setappdata(app.UIFigure,'WPDesignMosaicSaveRoot',root);
    editor=wpOpenDesignWorkspace(app);editorGuard=onCleanup(@()delete(editor));
    configure=getappdata(editor,'SetMosaicSettings');configure([-800 -600 800 600],[50 -50 1.3 10 0 5],false);
    currentZ=wpGetTrackedZ(app);
    expectedPlan=wpBuildDesignMosaicPlan([-800 -600 800 600],[currentZ currentZ],1.3,10,0,5,true);
    expectedMosaic=wpBuildChannelMosaic(expectedPlan,1.3,expectedPlan.Config.TileOverlap,false,5);
    expectedTiles=size(expectedMosaic.XY,1);
    button=findobj(editor,'Tag','DesignGrabMosaic');scene=getappdata(editor,'Scene');
    zMoves=app.hSI.hMotors.MoveCalls;
    for run=1:count
        fprintf('Starting Designer button repeat %d/%d\n',run,count);
        button.ButtonPushedFcn(button,[]);
        assert(app.hSI.GrabCalls==run&&numel(scene.Tiles)==expectedTiles);
        assert(all(cellfun(@(tile)abs(tile.XYZ(3)-currentZ)<=.01,scene.Tiles)));
        assert(strcmp(button.Enable,'on')&&app.hSI.hMotors.MoveCalls==zMoves);
        scene.Tiles={};scene.touch();refresh=getappdata(editor,'Refresh');refresh();drawnow;
    end
    assert(client.Counter==count*expectedTiles&&client.MoveAttempts==client.Counter+1);
    fprintf('PASS: %d actual Designer button callbacks, progress dialogs and timers; no network or hardware\n',count);
end
