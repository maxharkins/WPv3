function testStagePanelLifecycle(port)
% Closing stage controls must not leave listeners targeting deleted children.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    assignin('base','hSI',struct('hMotors',StageIntegrationTestMotor()));
    assignin('base','hSICtl',struct());
    app=WP(); cleanup=onCleanup(@()delete(app)); %#ok<NASGU>
    app.UIFigure.Visible='off';
    controller=getappdata(app.UIFigure,'WPStageController');
    if nargin>0
        app.Config.Stage=struct('Port',port,'Token','waypoint-local-simulator-token');
        controller.open(); window=stageWindow();
        button=findall(window,'Text','Connect'); callback=button.ButtonPushedFcn; callback(button,[]);
        started=tic;
        while ~app.Stage.IsReady
            app.Stage.service(); drawnow; pause(.01);
            assert(toc(started)<8,'Worker simulator did not connect.');
        end
    end
    for mode=1:3
        controller.open(); window=stageWindow(); lastwarn('');
        switch mode
            case 1
                close(window); % normal CloseRequestFcn path
            case 2
                delete(window); % direct destruction bypassing CloseRequestFcn
            case 3
                controls=findall(window);
                area=controls(arrayfun(@(h)isa(h,'matlab.ui.control.TextArea'),controls));
                assert(isscalar(area));
                listener=addlistener(area,'ObjectBeingDestroyed',@(~,~)controller.update()); %#ok<NASGU>
                delete(window); % update reentrantly while children are destroyed
        end
        assert(~isgraphics(window));
        for k=1:10
            app.Stage.service(); controller.update(); drawnow; pause(.02);
        end
        [message,~]=lastwarn;
        assert(isempty(message),'Panel teardown emitted a warning: %s',message);
        if nargin>0, assert(app.Stage.IsReady,'Closing controls interrupted the stage connection.'); end
    end
    % Partial child destruction must also be harmless while the panel exists.
    controller.open(); window=stageWindow(); controls=findall(window);
    areas=controls(arrayfun(@(h)isa(h,'matlab.ui.control.TextArea'),controls));
    delete(areas); lastwarn(''); controller.update(); drawnow;
    [message,~]=lastwarn; assert(isempty(message));
    close(window);
    % Reopening must create new controls and retain a functioning connection.
    controller.open(); window=stageWindow(); controller.update();
    assert(isgraphics(window));
    if nargin>0, assert(app.Stage.IsReady); end
    disp('Stage panel lifecycle passed.');
    function window=stageWindow()
        window=findall(groot,'Type','figure','Name','WayPoint stage');
        assert(isscalar(window));
    end
end
