function testDesignMosaic()
% Hardware-free coverage of standalone rectangular mosaic planning and UI.
    plan=wpBuildDesignMosaicPlan([-500 -300 500 300],[12 12],2,.1,7,5);
    mosaic=wpBuildChannelMosaic(plan,2,.1,false,5);
    assert(size(mosaic.XY,1)>1);
    assert(isequal(mosaic.Region_um,[-500 -300 500 300]));
    assert(all(cellfun(@(z)isequal(z,12),mosaic.Z)));
    assert(numel(wpMosaicVolumeGroups(mosaic))==1);
    assert(strcmp(plan.Config.ImagingFilePrefix,'design-mosaic'));
    plan=wpBuildDesignMosaicPlan([0;0;600;400],[-10;10],2,.2,5,6);
    mosaic=wpBuildChannelMosaic(plan,2,.2,false,6);
    assert(all(cellfun(@(z)isequal(z,mosaic.Z{1}),mosaic.Z)));
    assert(mosaic.Z{1}(1)==10&&mosaic.Z{1}(end)==-10&&max(abs(diff(mosaic.Z{1})))<=6);
    invalid={@()wpBuildDesignMosaicPlan([0 0 0 10],[0 0],2,.1,7,5), ...
        @()wpBuildDesignMosaicPlan([0 0 10 10],[5 0],2,.1,7,5), ...
        @()wpBuildDesignMosaicPlan([0 0 10 10],[0 0],2,NaN,7,5), ...
        @()wpBuildDesignMosaicPlan([0 0 10 10],[0 0],2,.1,101,5)};
    for k=1:numel(invalid)
        failed=false;try,invalid{k}();catch,failed=true;end
        assert(failed,'Invalid mosaic settings were accepted');
    end
    win=wpOpenDesignWorkspace([]);guard=onCleanup(@()delete(win));
    button=findobj(win,'Tag','DesignGrabMosaic');
    assert(isscalar(button)&&strcmp(button.Enable,'off'));
    setRegion=getappdata(win,'SetMosaicRegion');setRegion([-1800 -2200 -200 -400]);
    guides=findobj(win,'Tag','DesignMosaicGuides');
    assert(~guides.Value&&isempty(findobj(win,'Tag','DesignMosaicWaypoints')));
    guides.Value=true;guides.ValueChangedFcn(guides,[]);
    waypoints=findobj(win,'Tag','DesignMosaicWaypoints');assert(isscalar(waypoints)&&numel(waypoints.XData)>1);
    settings=getappdata(win,'MosaicSettings');assert(isequal(settings.Region,[-1800 -2200 -200 -400]));
    power=findobj(win,'Tag','DesignMosaic_power');assert(strcmp(power.Visible,'on')&&power.Value==0);
    zoom=findobj(win,'Tag','DesignField_diameter');assert(strcmp(zoom.Visible,'on')&&zoom.Value==1.3);
    oldCount=numel(waypoints.XData);
    zoom.Value=2;zoom.ValueChangedFcn(zoom,[]);
    settings=getappdata(win,'MosaicSettings');assert(settings.Values(3)==2);
    assert(numel(findobj(win,'Tag','DesignMosaicWaypoints').XData)>oldCount);
    stack=findobj(win,'Tag','DesignEnableMosaicStack');
    step=findobj(win,'Tag','DesignMosaic_zstep');
    assert(~stack.Value&&strcmp(step.Enable,'off'));
    configure=getappdata(win,'SetMosaicSettings');
    configure(settings.Region,[10 -10 2 10 0 6],true);
    assert(stack.Value&&strcmp(step.Enable,'on'));
    settings=getappdata(win,'MosaicSettings');
    assert(settings.StackEnabled&&isequal(settings.Values(1:2),[10 -10]));
    stack.Value=false;stack.ValueChangedFcn(stack,[]);
    assert(strcmp(step.Enable,'off'));
    fit=findobj(win,'Text','Fit');fit.ButtonPushedFcn(fit,[]);
    exportapp(win,fullfile(pwd,'build','design-mosaic-controls.png'));
    fprintf('PASS: Designer mosaic region, shared Z, validation and disconnected control\n');
end
