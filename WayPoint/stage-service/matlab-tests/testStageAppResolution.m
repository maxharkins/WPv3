function testStageAppResolution()
    app=StageTestApp();si=StageTestSI([]);app.hSI=si;
    cleanup=onCleanup(@()release(app,si)); %#ok<NASGU>
    display=timer('TimerFcn',{@wpStageDisplayTick,app,[]});
    displayCleanup=onCleanup(@()delete(display)); %#ok<NASGU>
    setappdata(app.UIFigure,'WPStageDisplayTimer',display);
    assert(isequal(wpResolveStageApp(),app),'Existing timer registration was not recovered');
    old=StageTestApp();delete(old);assert(isequal(wpResolveStageApp(old),app),'Deleted input handle was dereferenced');
    setappdata(app.UIFigure,'WPApp',app);assert(isequal(wpResolveStageApp(),app));
    other=StageTestApp();otherSI=StageTestSI([]);other.hSI=otherSI;
    otherCleanup=onCleanup(@()release(other,otherSI)); %#ok<NASGU>
    setappdata(other.UIFigure,'WPApp',other);
    expect(@()wpResolveStageApp(),'WPStage:AmbiguousApp');
    assert(isequal(wpResolveStageApp(app),app));
    delete(other);delete(otherSI);delete(si);
    expect(@()wpResolveStageApp(app),'WPStage:ScanImageUnavailable');
    delete(app);
    expect(@()wpResolveStageApp(),'WPStage:AppUnavailable');
    disp('PASS: current app discovery, stale input recovery, explicit choice, ambiguous app rejection and deleted ScanImage guard');
end
function expect(fn,id)
    try,fn();catch ME,assert(strcmp(ME.identifier,id));return;end
    error('Test:ExpectedError','Expected %s',id);
end
function release(app,si)
    if isvalid(app),delete(app);end
    if isvalid(si),delete(si);end
end
