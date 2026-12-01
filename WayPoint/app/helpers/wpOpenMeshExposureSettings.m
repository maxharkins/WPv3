function win=wpOpenMeshExposureSettings(app,visible)
% Runtime UI avoids changes to the App Designer binary or mosaic controls.
    if nargin<2, visible='on'; end
    win=uifigure('Name','STL ablation overlap','Position',[200 200 520 255], ...
        'Resize','off','Visible',visible);
    grid=uigridlayout(win,[5 1]); grid.RowHeight={28,32,70,25,30};
    grid.Padding=[15 12 15 12]; grid.RowSpacing=5;
    uilabel(grid,'Text','Exposure in shared tile regions','FontWeight','bold');
    policy='configured';
    if isfield(app.Settings,'MeshOverlapExposure'), policy=app.Settings.MeshOverlapExposure; end
    choice=uidropdown(grid,'Items',{'Repeat only the configured overlap width','Expose each region once'}, ...
        'ItemsData',{'configured','once'},'Value',policy,'Tag','MeshOverlapExposure');
    uilabel(grid,'Text',sprintf(['Tile Overlap = 0: shared regions are assigned to one tile.\n' ...
        'Positive overlap: repeat only a seam of the requested width,\n' ...
        'or choose single exposure regardless of field overlap.']), ...
        'WordWrap','on');
    uilabel(grid,'Text','STL ablation only. Apply, then click Plan ScanPaths.','FontSize',11);
    uibutton(grid,'Text','Apply and close','Tag','ApplyMeshOverlapExposure', ...
        'ButtonPushedFcn',@apply);
    function apply(~,~)
        wpSetMeshOverlapExposure(app,choice.Value);
        delete(win);
    end
end
