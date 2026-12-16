function testScanPlanPreview()
% Exercise metadata propagation and interactive threshold selection, no hardware.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'planning'));
    settings=struct('scan_hatch_spacing_um',.5, ...
        'slice_xy_resolution_um',1,'scan_tile_overlap_um',0);
    object=struct('Kind','image','Data',logical([1 0 1;1 0 1]), ...
        'FOV',[30 20],'XYZ',[0 0 0],'ScanSettings',settings);
    plan=sliceObject(object,struct(),FieldSize_um=100);
    tile=plan.Tiles(1);info=tile.PathInfo{1};xy=tile.PathsXY_um{1};
    assert(numel(tile.PathInfo)==numel(tile.PathsXY_um));
    assert(info.JumpThreshold_um==5);
    indices=info.ConnectorSegmentIndices;
    assert(~isempty(indices));
    delta=xy(indices+1,:)-xy(indices,:);
    assert(isequal(info.ConnectorLengths_um,hypot(delta(:,1),delta(:,2))));
    % Retain per-layer overrides without changing the generated path.
    custom=sliceObject(object,struct(),FieldSize_um=100,JumpThreshold_um=20);
    assert(custom.Tiles(1).PathInfo{1}.JumpThreshold_um==20);
    assert(isequal(custom.Tiles(1).PathsXY_um{1},xy));
    cfg=struct('Scanning',struct('BlankBeamInLargeJumps',true, ...
        'JumpThreshold_um',1));
    blanked=sliceObject(object,cfg,FieldSize_um=100);
    maskInfo=blanked.Tiles(1).PathInfo{1};
    assert(maskInfo.JumpThreshold_um==1 && maskInfo.BlankBeamInLargeJumps);
    expected=true(size(info.LaserOn));
    expected(indices(info.ConnectorLengths_um>1))=false;
    assert(isequal(maskInfo.LaserOn,expected));
    assert(isequal(blanked.Tiles(1).PathsXY_um{1},xy));
    fig=showScanPlan(plan,Visible="off");guard=onCleanup(@()delete(fig)); %#ok<NASGU>
    field=findall(fig,'Tag','WPJumpThreshold');
    usePlan=findall(fig,'Tag','WPUsePlanThreshold');
    overlay=findall(fig,'Tag','WPLongConnectors');
    assert(field.Value==5 && usePlan.Value);
    assert(sum(isfinite(overlay.XData))==2*sum(info.ConnectorLengths_um>5));
    % At equality the connector is not a large jump.
    field.Value=max(info.ConnectorLengths_um);
    field.ValueChangedFcn(field,[]);
    overlay=findall(fig,'Tag','WPLongConnectors');
    assert(~usePlan.Value && ~any(isfinite(overlay.XData)));
    % Zero highlights every nonzero connector; restoring plan resets to 5 µm.
    field.Value=0;field.ValueChangedFcn(field,[]);
    overlay=findall(fig,'Tag','WPLongConnectors');
    assert(sum(isfinite(overlay.XData))==2*sum(info.ConnectorLengths_um>0));
    usePlan.Value=true;usePlan.ValueChangedFcn(usePlan,[]);
    assert(field.Value==5);
    % Changing layer restores that layer's default; an explicit override persists.
    plan.Tiles(1).Z=[0 1];
    plan.Tiles(1).PathsXY_um={xy,xy};
    info.JumpThreshold_um=10;plan.Tiles(1).PathInfo={tile.PathInfo{1},info};
    fig2=showScanPlan(plan,JumpThreshold_um=50,Visible="off");
    guard2=onCleanup(@()delete(fig2)); %#ok<NASGU>
    layer=findall(fig2,'Tag','WPPreviewLayer');
    field2=findall(fig2,'Tag','WPJumpThreshold');
    layer.Value='2';layer.ValueChangedFcn(layer,[]);assert(field2.Value==50);
    mode=findall(fig2,'Tag','WPUsePlanThreshold');
    mode.Value=true;mode.ValueChangedFcn(mode,[]);assert(field2.Value==10);
    disp('PASS: raster connector propagation, plan defaults, threshold equality and live preview controls');
end
