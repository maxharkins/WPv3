function testMosaicImagePlacement()
% Orientation and footprint checks; no microscope/session connection.
    [fov,cal]=wpImagingFOV(1.3);assert(all(abs(fov-[630.851668 630.851668])<.001));
    zoom=[1 1.3 2 4 8 16];
    [fx,fy]=zoom2microns(zoom);
    [zx,zy]=microns2zoom(fx,fy);
    assert(all(abs(zx-zoom)<1e-10)&&all(abs(zy-zoom)<1e-10));
    assert(max(abs(fx-[819.2 629.185868 410.695187 204.527297 102.972067 51.264080])./fx)<.005);
    assert(all(abs(cal.FOV_um(:).'-fov)<1e-8));
    assert(all(abs(wpImagingFOV(2.6)-fov/2)<1e-8));
    tile=struct('FOV',cal.LegacyFOV_um,'Key','design-mosaic:C:\saved.tif:1');
    assert(all(abs(wpDesignTileFOV(tile)-fov)<1e-8));
    tile.Key='C:\reference.tif';assert(isequal(wpDesignTileFOV(tile),cal.LegacyFOV_um));
    win=wpOpenDesignWorkspace([]);guard=onCleanup(@()delete(win));scene=getappdata(win,'Scene');
    scene.addTile([1 2;3 4],[0 0 0],[10 20],'reference');refresh=getappdata(win,'Refresh');refresh();
    picture=findobj(win,'Type','image');assert(isscalar(picture));
    assert(isequal(picture.XData,[-5 5])&&isequal(picture.YData,[10 -10]));
    scene.Tiles={};
    root=fileparts(fileparts(fileparts(mfilename('fullpath'))));
    file=fullfile(root,'build','hardware-trace-20261124-034648','raw', ...
        'design-mosaic-20261124-035519-974-capture_00001.tif');
    info=imfinfo(file);
    for k=1:numel(info)
        token=regexp(info(k).ImageDescription,'CustomMetadataJSON:(.*)','tokens','once');md=jsondecode(token{1});
        scene.addTile(imread(file,k),md.xyz_um,md.fov_um,sprintf('design-mosaic:%s:%d',file,k));
        scene.ViewZ=md.xyz_um(3);
    end
    scene.touch();refresh();fit=findobj(win,'Text','Fit');fit.ButtonPushedFcn(fit,[]);
    exportapp(win,fullfile(root,'build','corrected-mosaic-designer.png'));
    fprintf('PASS: image Y orientation, measured footprint, zoom scaling, legacy captures and reference-image preservation\n');
end
