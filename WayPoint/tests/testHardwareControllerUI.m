function testHardwareControllerUI()
% Exercise hardware-mode wiring using loopback fixtures, without devices.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'scanning'),fullfile(root,'app','helpers'),fullfile(root,'movement'));
    scan=tcpserver('127.0.0.1',freePort()); configureTerminator(scan,'LF');
    stage=tcpserver('127.0.0.1',freePort()); configureTerminator(stage,'LF');
    configureCallback(scan,'terminator',@scanReply);
    configureCallback(stage,'terminator',@stageReply);
    position=[-878 207 15]; allowed=true; moves=0;
    app.UIFigure=uifigure('Visible','off');
    setappdata(app.UIFigure,'FixtureMoves',0);
    figCleanup=onCleanup(@()delete(app.UIFigure)); %#ok<NASGU>
    grid=uigridlayout(app.UIFigure,[2 6]);
    app.StartScanButton=uibutton(grid); app.CancelScanButton=uibutton(grid);
    app.SliceButton=uibutton(grid); app.ScanStatusLabel=uilabel(grid);
    app.StagePositionLabel=uilabel(grid); app.MainToolbar=uitoolbar(app.UIFigure);
    app.hScanPlan=[];
    h=struct('stageReference','test-reference','stageScale',[1 1 -1],'stageOffset',[-878 207 15]);
    config=struct('ScanPort',scan.ServerPort,'StagePort',stage.ServerPort,'Hardware',h);
    controller=WPControllerUI(app,config);
    cleanup=onCleanup(@()delete(controller)); %#ok<NASGU>
    waitFor(@()isequal(wpReadStagePosition(app),[0 0 0]));
    tool=findall(app.UIFigure,'Tag','WPStageTool'); tool.ClickedCallback([],[]);
    panel=findall(groot,'Type','figure','Name','WayPoint stage'); panel.Visible='off';
    for axis='XYZ'
        field=findall(panel,'Tag',['WPStage' axis]); field.Value=0;
    end
    move=findall(panel,'Type','uibutton','Text','Move XYZ');
    waitFor(@()strcmp(move.Enable,'on'));
    move.ButtonPushedFcn([],[]);
    waitFor(@()getappdata(app.UIFigure,'FixtureMoves')==1);
    waitFor(@()isequal(wpReadStagePosition(app),[878 -207 15]));
    allowed=false;
    waitFor(@()strcmp(move.Enable,'off'));
    move.ButtonPushedFcn([],[]); pause(.1); drawnow;
    assert(moves==1,'Disabled manual authority dispatched another move.');
    % A simulation client must reject a hardware endpoint.
    delete(controller); clear cleanup
    other=tcpserver('127.0.0.1',freePort()); configureTerminator(other,'LF');
    configureCallback(other,'terminator',@scanReply);
    client=WPScanControllerClient(other.ServerPort);
    clientCleanup=onCleanup(@()delete(client)); %#ok<NASGU>
    waitFor(@()~isempty(client.LastError));
    assert(~client.Connected && contains(client.LastError,'simulation'));
    disp('Hardware UI mode, stage coordinates and manual authority checks passed without devices');
    function scanReply(socket,~)
        readline(socket);
        s=struct('v',1,'ok',true,'mode','hardware','state','Idle','job','', ...
            'completed',0,'layers',0,'error','','session','test','run',0,'lastCommand',0);
        writeline(socket,jsonencode(s));
    end
    function stageReply(socket,~)
        request=jsondecode(char(readline(socket)));
        s=struct('v',1,'ok',true,'mode','hardware','session','stage-test','reference','test-reference');
        if strcmp(request.op,'jog')
            assert(allowed && strcmp(request.session,'stage-test') && strcmp(request.reference,'test-reference'));
            moves=moves+1; position=[request.x request.y request.z];
            setappdata(app.UIFigure,'FixtureMoves',moves);
        else
            s.ready=true; s.valid=true; s.moving=false; s.manualAllowed=allowed;
            s.x=position(1); s.y=position(2); s.z=position(3);
        end
        writeline(socket,jsonencode(s));
    end
end
function port=freePort()
    socket=java.net.ServerSocket(0); port=double(socket.getLocalPort()); socket.close();
end
function waitFor(predicate)
    started=tic;
    while ~predicate()
        drawnow; pause(.02);
        assert(toc(started)<10,'Timed out waiting for offline UI fixture.');
    end
end
