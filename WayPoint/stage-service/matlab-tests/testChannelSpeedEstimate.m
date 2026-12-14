function testChannelSpeedEstimate()
% Speed edits update the channel estimate while retaining prepared geometry and fixed connector speed.
    win=wpOpenDesignWorkspace([]);guard=onCleanup(@()delete(win)); %#ok<NASGU>
    scene=getappdata(win,'Scene');scene.addChannel([0 0 0],[600 0 0],30);
    select=getappdata(win,'Select');select(1);
    slice=findobj(win,'Tag','DesignSlice');speed=findobj(win,'Tag','DesignScanSpeed');
    start=findobj(win,'Tag','DesignAblationStart');label=findobj(win,'Tag','DesignRunTimes');
    slice.ButtonPushedFcn(slice,[]);
    design=getappdata(win,'DesignController');base=design.hScanPlan.Objects{1};
    for value=[8 4]
        speed.Value=value;speed.ValueChangedFcn(speed,[]);
        updated=design.hScanPlan.Objects{1};
        connector=base.Estimate.ConnectorTraversal_s;
        expectedTraversal=(base.Estimate.Traversal_s-connector)*base.Config.ScanSpeed_mm_s/value+connector;
        expectedDuration=mean(base.Estimate.AblationRange_s)-base.Estimate.Traversal_s+expectedTraversal;
        assert(abs(updated.Estimate.Traversal_s-expectedTraversal)<1e-10);
        assert(abs(design.hScanPlan.Duration_s-expectedDuration)<1e-8);
        assert(contains(label.Text,wpFormatDuration(expectedDuration))&&strcmp(start.Enable,'on'));
        assert(updated.Estimate.ConnectorTraversal_s==connector&&design.PlanIsCurrent);
        assert(isequal(updated.Tiles(1).Segments,base.Tiles(1).Segments));
    end
    fprintf('PASS: channel speed edits refresh estimate with fixed-speed connectors and reuse geometry\n');
end
