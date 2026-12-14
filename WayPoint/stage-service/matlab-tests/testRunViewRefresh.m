function testRunViewRefresh()
    app=RunViewTestApp();cleanup=onCleanup(@()release(app)); %#ok<NASGU>
    scene=app.hDesign.hScene;scene.addCircle([20 30],40,[0 10]);
    old=wpOpenDesignWorkspace(app,false,true);setappdata(old,'Dirty',true);
    snapshot=scene.snapshot();
    win=wpRefreshDesignView(app);assert(~isgraphics(old)&&isgraphics(win));
    assert(isequaln(snapshot,scene.snapshot())&&isequal(app.hDesign.hScene,scene));
    assert(isequal(getappdata(win,'Dirty'),true),'View refresh lost unsaved-scene protection');
    assert(~isempty(findobj(win,'Tag','DesignRunState')));
    delete(win);
    fprintf('PASS: view refresh loads new controls, preserves the scene and retains unsaved-change protection\n');
end
function release(app)
    if isgraphics(app.hDesign.hWindow),delete(app.hDesign.hWindow);end
    if isvalid(app),delete(app);end
end
