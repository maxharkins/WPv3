function wpRefreshMosaicImages(app)
    if ~isvalid(app) || ~isgraphics(app.UIFigure), return; end
    guides=findall(app.SceneAxes,'Tag','WPMosaicGuide');
    set(guides,'Visible',matlab.lang.OnOffSwitchState(app.ShowGuidesCheckBox.Value));
    images=reshape(findall(app.SceneAxes,'Tag','WPMosaicImage'),1,[]);
    if isempty(images), return; end
    depths=arrayfun(@(h)h.UserData.xyz_um(3),images);
    [~,nearest]=min(abs(depths-app.ViewZEditField.Value));
    selectedZ=depths(nearest);
    for h=images
        md=h.UserData;
        visible=app.ShowMosaicCheckBox.Value && (app.ShowOtherDepthsCheckBox.Value || ...
            abs(md.xyz_um(3)-selectedZ)<1e-6);
        h.Visible=matlab.lang.OnOffSwitchState(visible);
    end
end
