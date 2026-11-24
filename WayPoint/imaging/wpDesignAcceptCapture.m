function wpDesignAcceptCapture(app,capture,phase)
% Feed acquired planes into the design scene without opening a window.
    if nargin<3,phase='capture';end
    scene=getappdata(app.UIFigure,'WPDesignScene');
    if isempty(scene)||~isvalid(scene),return;end
    md=capture.metadata;
    if ~all(isfield(md,{'xyz_um','fov_um'})),return;end
    if isfield(capture,'pageIndex')&&~isempty(capture.pageIndex)
        pages=capture.pageIndex;
        % One first-channel frame per acquired plane; preserve measured Z.
        [~,keep]=unique(pages(:,1:2),'rows','stable');pages=pages(keep,:);
        for k=1:size(pages,1)
            plane=md;
            if isfield(capture,'planeMetadata')&&numel(capture.planeMetadata)>=pages(k,2)
                plane=capture.planeMetadata{pages(k,2)};
            elseif numel(unique(pages(:,2)))>1
                continue; % Do not assign a stack to an invented single Z.
            end
            data=imread(capture.files{pages(k,5)},pages(k,4));
            key=sprintf('%s:%s:%d',phase,capture.files{pages(k,5)},pages(k,4));
            scene.addTile(data,plane.xyz_um,plane.fov_um,key);
        end
    else
        info=imfinfo(capture.files{1});
        if numel(info)~=1,return;end
        scene.addTile(imread(capture.files{1}),md.xyz_um,md.fov_um,[phase ':' capture.files{1}]);
    end
    refresh=getappdata(app.UIFigure,'WPDesignRefresh');
    if isa(refresh,'function_handle'),refresh();end
end
