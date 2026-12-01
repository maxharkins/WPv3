function testMosaicDesignerLifetime(count)
% Repeated actual button callbacks with fake devices and no network/hardware.
    if nargin<1,count=20;end
    app=StageTestApp;guard=onCleanup(@()delete(app));app.hSI=ChannelTestSI;
    client=MosaicMemoryStageClient;setappdata(app.UIFigure,'WPStageClient',client);
    root=fullfile(fileparts(fileparts(fileparts(mfilename('fullpath')))),'build','designer-lifetime');
    setappdata(app.UIFigure,'WPDesignMosaicSaveRoot',root);
    editor=wpOpenDesignWorkspace(app);editorGuard=onCleanup(@()delete(editor));
    configure=getappdata(editor,'SetMosaicSettings');configure([-800 -600 800 600],[10 10 1.3 10 0 5]);
    expectedPlan=wpBuildDesignMosaicPlan([-800 -600 800 600],[10 10],1.3,.1,0,5);
    expectedMosaic=wpBuildChannelMosaic(expectedPlan,1.3,.1,false,5);
    expectedTiles=size(expectedMosaic.XY,1);
    button=findobj(editor,'Tag','DesignGrabMosaic');scene=getappdata(editor,'Scene');
    zMoves=app.hSI.hMotors.MoveCalls;
    for run=1:count
        fprintf('Starting Designer button repeat %d/%d\n',run,count);
        button.ButtonPushedFcn(button,[]);
        assert(app.hSI.GrabCalls==run&&numel(scene.Tiles)==expectedTiles);
        assert(strcmp(button.Enable,'on')&&app.hSI.hMotors.MoveCalls==zMoves);
        scene.Tiles={};scene.touch();refresh=getappdata(editor,'Refresh');refresh();drawnow;
    end
    fprintf('PASS: %d actual Designer button callbacks, progress dialogs and timers; no network or hardware\n',count);
end
