function testScenePlot()
% Actual app, mesh projection and placement without a connected microscope.
    root=fileparts(fileparts(mfilename('fullpath'))); addpath(genpath(root));
    assignin('base','hSI',struct('hMotors',StageIntegrationTestMotor()));
    assignin('base','hSICtl',struct());
    app=WP(); cleanup=onCleanup(@()delete(app));
    app.UIFigure.Visible='off';
    mesh=WPScene.createObject('mesh','triangle','Points',[0 0 5;10 0 5;0 10 15], ...
        'Faces',[1 2 3]);
    app.hScene=WPScene(mesh); refreshObjectList(app,1); refreshPlot(app);
    xy=findall(app.SceneAxes,'Tag','WPSceneObject');
    xz=findall(app.ZViewAxes,'Tag','WPSceneObject');
    assert(isequal(xy.Vertices,mesh.Points(:,1:2)));
    assert(isequal(xz.Vertices,mesh.Points(:,[1 3])));
    app.hScanPlan=struct('old',true);
    translateSceneObject(app,[20 30 -4]);
    assert(isequal(app.hScene.hObjects{1}.Points,mesh.Points+[20 30 -4]));
    xz=findall(app.ZViewAxes,'Tag','WPSceneObject');
    assert(isequal(xz.Vertices,mesh.Points(:,[1 3])+[20 -4]));
    assert(app.hScene.hObjects{1}.SlicesDirty && isempty(app.hScanPlan));
    controller=getappdata(app.UIFigure,'WPStageController');
    stage=VirtualStage(@(~)[],'StartTimer',false);
    stageCleanup=onCleanup(@()delete(stage));
    app.Stage=stage; id=stage.connect();
    s=VirtualStage.initialState(); s.Position=[10 20]; s.PositionValid=true;
    s.PositionSource='Encoder';
    s.CoordinateReferenceID='test'; s.ConnectionState='Ready';
    s.MotionState='Idle'; s.MotionSource='None'; s.SettingsValid=true; s.Settled=true;
    stage.receive(struct('Type','Handshake','CommandID',id,'Validated',true, ...
        'ProtocolVersion',1,'SessionID','test','SequenceNumber',1, ...
        'State',s,'SampleAge_s',0,'TransportDelayBound_s',0.01));
    controller.update(); marker=findall(app.SceneAxes,'Tag','WPStagePosition');
    profile=wpObjectiveProfile(app.Config.ObjectiveId);
    fov=profile.Coefficient_um/app.Config.Imaging.Zoom;
    assert(isequal(marker.Position,[10-fov/2 20-fov/2 fov fov]));
    changed=0; listener=addlistener(marker,'Position','PostSet',@countChange);
    controller.update(); controller.update(); assert(changed==0);
    stage.setOrigin(); controller.update(); assert(changed==1);
    refreshPlot(app); assert(isvalid(marker));
    delete(listener);
    fprintf('testScenePlot passed\n');
    function countChange(~,~), changed=changed+1; end
end
