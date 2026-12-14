function testSavedScanpathUI()
% Real Design callbacks retain prepared geometry for power and speed edits.
    win=wpOpenDesignWorkspace([]);
    cleanup=onCleanup(@()delete(win));
    design=getappdata(win,'DesignController');scene=design.hScene;
    scene.addCircle([0 0],10,[0 2]);
    refresh=getappdata(win,'Refresh');refresh();
    for tag={'DesignSaveScanpath','DesignImportScanpath','DesignMoveScanpath'}
        assert(isscalar(findobj(win,'Tag',tag{1})));
    end
    slice=findobj(win,'Tag','DesignSlice');slice.ButtonPushedFcn(slice,[]);
    assert(design.PlanIsCurrent);before=design.hScanPlan.Objects{1}.Tiles;
    speed=findobj(win,'Tag','DesignScanSpeed');speed.Value=40;speed.ValueChangedFcn(speed,[]);
    assert(design.PlanIsCurrent&&design.hScanPlan.Objects{1}.Config.ScanSpeed_mm_s==40);
    assert(isequal(before,design.hScanPlan.Objects{1}.Tiles));
    start=findobj(win,'Tag','DesignAblationStart');assert(strcmp(start.Enable,'on'));
    selector=getappdata(win,'Select');selector(1);
    speed.Value=20;speed.ValueChangedFcn(speed,[]);
    assert(design.PlanIsCurrent&&design.hScanPlan.Objects{1}.Config.ScanSpeed_mm_s==20);
    assert(isequal(before,design.hScanPlan.Objects{1}.Tiles));
    powerLabel=findobj(win,'Text','Power (%)');
    fields=findobj(powerLabel.Parent,'Type','uinumericeditfield');
    power=fields(arrayfun(@(h)h.Layout.Row==6,fields));
    power.Value=23;power.ValueChangedFcn(power,[]);
    assert(design.PlanIsCurrent&&design.hScanPlan.Objects{1}.Config.Power_pct==23);
    assert(isequal(before,design.hScanPlan.Objects{1}.Tiles));
    fprintf('PASS: scanpath menus and live power/speed edits retain Start and exact geometry\n');
end
