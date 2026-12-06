function testDesignScanQueue()
% Exercise the full offline entry point and the Design controls.
    app = WP(Debug=true);
    appCleanup = onCleanup(@()delete(app)); %#ok<NASGU>
    assert(app.Debug && isempty(app.hSI) && isempty(app.hSICtl));
    assert(~isappdata(app.UIFigure,'WPStageClient'));
    design = app.hDesign;
    win = design.hWindow;
    assert(isgraphics(win) && strcmp(win.Visible,'on') && strcmp(app.UIFigure.Visible,'off'));
    assert(isequal(wpOpenDesignWorkspace(app),win));
    assert(isequal(design.hWindow,win));
    pdtLabel=findobj(win,'Text','Equivalent PDT at 500 nm (ms)');
    pdt=findobj(pdtLabel.Parent,'Type','uinumericeditfield');
    readonly=arrayfun(@(h)strcmp(h.Editable,'off'),pdt);
    assert(any(readonly));
    assert(isempty(findobj(win,'Text','Beam waist (µm)')));
    assert(isempty(findobj(win,'Text','Beam overlap (%)')));
    scene = design.hScene;
    scene.addCircle([0 0],15,[0 4]);
    scene.addCircle([0 0],15,[0 0]);
    config = design.DefaultScanSettings;
    config.Power_pct = 10;
    scene.setScanSettings(1,config);
    config.Power_pct = 20;
    scene.setScanSettings(2,config);
    refresh = getappdata(win,'Refresh');
    refresh();

    click(win,'DesignSlice');
    assert(design.PlanIsCurrent);
    parts = design.hScanPlan.Objects;
    assert(numel(parts)==2 && isequal(parts{1}.Tiles.XY,parts{2}.Tiles.XY));
    assert(parts{1}.Config.Power_pct==10 && parts{2}.Config.Power_pct==20);

    debug = findobj(win,'Text','Inspect scan plan…');
    debug.MenuSelectedFcn(debug,[]);
    inspector = findall(groot,'Tag','DesignScanInspector');
    objectPicker = findobj(inspector,'Tag','DesignInspectObject');
    layerPicker = findobj(inspector,'Tag','DesignInspectZ');
    layerPicker.Value = 2;
    layerPicker.ValueChangedFcn(layerPicker,[]);
    objectPicker.Value = 2;
    objectPicker.ValueChangedFcn(objectPicker,[]);
    values = findobj(inspector,'Tag','DesignInspectConfig').Value;
    assert(any(contains(string(values),'Power: 20 %')));

    click(win,'DesignAblationStart');
    assert(isequal(design.RunStatus,{'Running','Pending'}));
    start = tic;
    while ~all(strcmp(design.RunStatus,'Completed')) && toc(start)<5
        pause(.05);
    end
    assert(all(strcmp(design.RunStatus,'Completed')));

    objects = findobj(win,'Tag','DesignObjects');
    objects.HTMLEventReceivedFcn(objects,struct('HTMLEventName','select', ...
        'HTMLEventData',struct('Indices',[1 2],'Revision',scene.Revision)));
    group = findobj(win,'Text','Group scan settings');
    group.MenuSelectedFcn(group,[]);
    config.Power_pct = 10;
    config.ScanSpeed_mm_s = 10;
    scene.setScanSettings(2,config);
    assert(~design.PlanIsCurrent);
    saved = scene.snapshot();
    copy = WPDesignScene;
    copy.restore(saved);
    assert(isequal(copy.scanSettings(1,config),copy.scanSettings(2,config)));
    assert(strcmp(copy.scanGroup(1),copy.scanGroup(2)));
    copy.ungroupScanSettings(2);
    config.Power_pct = 30;
    copy.setScanSettings(2,config);
    recipe = copy.scanSettings(1,config);
    assert(recipe.Power_pct==10 && recipe.ScanSpeed_mm_s==10);
    refresh();
    assert(strcmp(findobj(win,'Tag','DesignAblationStart').Enable,'off'));
    click(win,'DesignSlice');
    assert(design.PlanIsCurrent && design.hScanPlan.Objects{1}.Config.ScanSpeed_mm_s==10);

    click(win,'DesignAblationStart');
    cancel = findobj(win,'Text','Cancel','Type','uibutton');
    cancel.ButtonPushedFcn(cancel,[]);
    assert(isequal(design.RunStatus,{'Cancelled','Pending'}));
    scene.Objects{1}.Name = 'First';
    scene.Objects{2}.Name = 'Second';
    scene.touch();
    refresh();
    objects.HTMLEventReceivedFcn(objects,struct('HTMLEventName','reorder', ...
        'HTMLEventData',struct('Indices',2,'Target',1,'Revision',scene.Revision)));
    assert(isequal(objects.Data.Names,{'Second','First'}));
    assert(~design.PlanIsCurrent);
    click(win,'DesignSlice');
    assert(strcmp(design.hScanPlan.Objects{1}.DesignObject.Name,'Second'));

    command = @(name)objects.HTMLEventReceivedFcn(objects,struct( ...
        'HTMLEventName','command','HTMLEventData',name));
    command('copy');
    command('paste');
    assert(strcmp(scene.Objects{3}.Name,'Second copy') && isempty(scene.Objects{3}.ScanGroup));
    command('duplicate');
    assert(numel(scene.Objects)==4);
    command('delete');
    assert(numel(scene.Objects)==3);
    command('undo');
    assert(numel(scene.Objects)==4);
    disp('PASS: offline WP, separate overlapping plans, inspector, grouping, sequential run, and cancel');
end

function click(win,tag)
    control = findobj(win,'Tag',tag);
    assert(isscalar(control) && strcmp(control.Enable,'on'));
    control.ButtonPushedFcn(control,[]);
end
