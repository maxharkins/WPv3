function groups=wpScanLayerGroups(tile,settings)
% Small planned Z steps stream together; gaps and tile boundaries separate streams.
    if strcmp(settings.StartZStack,'Deep'), [~,order]=sort(tile.Z,'descend');
    else, [~,order]=sort(tile.Z,'ascend'); end
    spacing=settings.ZSpacing_um;
    validateattributes(spacing,{'numeric'},{'scalar','real','finite','positive'});
    tolerance=max(.1,.05*spacing);
    breaks=find(abs(diff(tile.Z(order)))>spacing+tolerance);
    edges=[0 breaks numel(order)]; groups=cell(1,numel(edges)-1);
    for k=1:numel(groups), groups{k}=order(edges(k)+1:edges(k+1)); end
end
