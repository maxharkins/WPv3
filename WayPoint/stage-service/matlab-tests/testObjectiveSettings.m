function testObjectiveSettings()
% Exercise the real Advanced Settings dialog with no hardware connection.
    groups={'WayPoint','WayPoint','WayPoint','WayPointDesign','WayPointDesign'};
    keys={'ObjectiveId',matlab.lang.makeValidName('AblationMinZoom_olympus-20x-095w'), ...
        matlab.lang.makeValidName('AblationMinZoom_olympus-10x-030'),'Ablation','SaveScanFiles'};
    had=false(size(keys));old=cell(size(keys));
    for k=1:numel(keys)
        had(k)=ispref(groups{k},keys{k});if had(k),old{k}=getpref(groups{k},keys{k});end
    end
    guard=onCleanup(@()restore(groups,keys,had,old)); %#ok<NASGU>
    setpref('WayPoint',keys{2},1);setpref('WayPoint',keys{3},4);
    setpref('WayPoint','ObjectiveId','olympus-20x-095w');
    setpref('WayPointDesign','SaveScanFiles',false);
    win=wpOpenDesignWorkspace([]);winGuard=onCleanup(@()closeWindows(win)); %#ok<NASGU>
    menu=findobj(win,'Text','Advanced Settings…');menu.MenuSelectedFcn(menu,[]);
    popup=findall(groot,'Tag','WPObjectiveSettings');assert(isscalar(popup));
    logging=findobj(popup,'Tag','WPSaveScanFiles');assert(~logging.Value);logging.Value=true;
    picker=findobj(popup,'Tag','WPObjectiveSelector');cutoff=findobj(popup,'Tag','WPAblationMinZoom');
    requested=findobj(popup,'Tag','WPAblationRequestedZoom');status=findobj(popup,'Tag','WPAblationFieldStatus');
    assert(cutoff.Value==1);
    picker.Value='olympus-10x-030';picker.ValueChangedFcn(picker,[]);assert(cutoff.Value==4);
    requested.Value=2;requested.ValueChangedFcn(requested,[]);assert(contains(status.Text,'411.6 um per side'));
    cutoff.Value=8;cutoff.ValueChangedFcn(cutoff,[]);assert(contains(status.Text,'205.8 um per side'));
    save=findobj(popup,'Text','Save');save.ButtonPushedFcn(save,[]);
    assert(~isgraphics(popup));p=wpObjectiveProfile();assert(strcmp(p.Id,'olympus-10x-030')&&p.AblationMinZoom==8);
    assert(getpref('WayPointDesign','SaveScanFiles'));
    assert(zoom2microns(1)==1646.291267676838);
    menu.MenuSelectedFcn(menu,[]);popup=findall(groot,'Tag','WPObjectiveSettings');
    logging=findobj(popup,'Tag','WPSaveScanFiles');assert(logging.Value);logging.Value=false;
    cutoff=findobj(popup,'Tag','WPAblationMinZoom');assert(cutoff.Value==8);
    picker=findobj(popup,'Tag','WPObjectiveSelector');picker.Value='olympus-20x-095w';picker.ValueChangedFcn(picker,[]);
    assert(cutoff.Value==1);cancel=findobj(popup,'Text','Cancel');cancel.ButtonPushedFcn(cancel,[]);
    p=wpObjectiveProfile();assert(strcmp(p.Id,'olympus-10x-030'),'Cancel changed selected objective');
    assert(getpref('WayPointDesign','SaveScanFiles'),'Cancel changed logging preference');
    disp('PASS: real objective selector, cutoff preview, persistence, per-objective values, offline Save and Cancel');
end
function closeWindows(win)
    popup=findall(groot,'Tag','WPObjectiveSettings');delete(popup);
    if isgraphics(win),delete(win);end
end
function restore(groups,keys,had,old)
    for k=1:numel(keys)
        if had(k),setpref(groups{k},keys{k},old{k});elseif ispref(groups{k},keys{k}),rmpref(groups{k},keys{k});end
    end
end
