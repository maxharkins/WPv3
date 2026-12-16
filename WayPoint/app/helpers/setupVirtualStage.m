function setupVirtualStage(app)
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    addpath(fullfile(root,'movement','virtualstage'));
    if isappdata(app.UIFigure,'WPStageController'), return; end
    controller=WPStageController(app);
    setappdata(app.UIFigure,'WPStageController',controller);
    cleanup=addlistener(app.UIFigure,'ObjectBeingDestroyed',@(~,~) delete(controller));
    setappdata(app.UIFigure,'WPStageCleanup',cleanup);
end
