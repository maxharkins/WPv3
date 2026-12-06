function added=wpDesignAcceptCapture(app,capture,phase)
% Feed acquired planes into the design scene without opening a window.
    if nargin<3,phase='capture';end
    wpMosaicHardwareTrace('designer_accept_enter',struct('phase',phase));
    added=0;
    if isobject(app) && isprop(app,'hDesign')
        scene = app.hDesign.hScene;
    else
        scene = getappdata(app.UIFigure,'WPDesignScene');
    end
    md=capture.metadata;
    if ~all(isfield(md,{'xyz_um','fov_um'}))
        error('WPDesign:CaptureMetadata','Captured image is missing measured XYZ or calibrated field of view.');
    end
    if isempty(scene)||~isvalid(scene)
        scene = WPDesignScene;
    end
    if isempty(scene.Objects) && isempty(scene.Tiles)
        scene.ViewZ = md.xyz_um(3);
    end
    setappdata(app.UIFigure,'WPDesignScene',scene);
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
            added=added+1;
        end
    else
        info=imfinfo(capture.files{1});
        singlePlane=isfield(md,'design_single_plane')&&isequal(md.design_single_plane,true);
        if numel(info)~=1&&~singlePlane
            error('WPDesign:CapturePlanes','Multi-page capture needs per-plane positions or an explicit fixed-Z capture marker.');
        end
        % At fixed Z, multiple TIFF pages may be frames/channels. Display
        % the first saved channel/frame rather than dropping the capture.
        scene.addTile(imread(capture.files{1},1),md.xyz_um,md.fov_um,[phase ':' capture.files{1}]);
        added=1;
    end
    refresh=getappdata(app.UIFigure,'WPDesignRefresh');
    wpMosaicHardwareTrace('designer_accept_tiles_added',struct('added',added));
    if isa(refresh,'function_handle'),refresh();end
    wpMosaicHardwareTrace('designer_accept_return');
end
