function wpShowMosaicCapture(app,capture)
% Draw each saved Z plane on the XY axes, preserving the user's view limits.
    if ~isprop(app,'SceneAxes'), return; end
    ax=app.SceneAxes; limits=[ax.XLim ax.YLim]; ax.NextPlot='add';
    guard=onCleanup(@()restoreView(ax,limits));
    pages=[];
    if isfield(capture,'pageIndex'), pages=capture.pageIndex; end
    if isempty(pages)
        pages=[1 1 1 1 1];
    end
    [~,keep]=unique(pages(:,1:2),'rows','stable');
    for k=reshape(keep,1,[])
        md=capture.metadata;
        if isfield(capture,'planeMetadata') && numel(capture.planeMetadata)>=k
            md=capture.planeMetadata{k};
        end
        if ~all(isfinite(md.xyz_um)), continue; end
        data=imread(capture.files{pages(k,5)},pages(k,4));
        h=image(ax,'XData',md.xyz_um(1)+[-1 1]*md.fov_um(1)/2, ...
            'YData',md.xyz_um(2)+[1 -1]*md.fov_um(2)/2,'CData',data, ...
            'CDataMapping','scaled','Tag','WPMosaicImage','HitTest','off','UserData',md);
        colormap(ax,gray); uistack(h,'bottom');
    end
    wpRefreshMosaicImages(app);
end
function restoreView(ax,limits)
    if isgraphics(ax), ax.XLim=limits(1:2); ax.YLim=limits(3:4); end
end
