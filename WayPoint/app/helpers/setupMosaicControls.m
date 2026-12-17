function setupMosaicControls(app)
% Runtime callbacks keep both executable and editable App Designer models intact.
    setupSceneNavigation(app);
    app.DrawMosaicButton.ButtonPushedFcn=@(~,~)wpConfigureMosaic(app);
    app.GrabMosaicButton.ButtonPushedFcn=@(~,~)wpGrabMosaic(app);
    app.GrabMosaicButton.Tooltip='Acquire and save a mosaic as TIFF tiles with a manifest';
    app.ShowMosaicCheckBox.ValueChangedFcn=@(~,~)wpRefreshMosaicImages(app);
    app.ShowGuidesCheckBox.ValueChangedFcn=@(~,~)wpRefreshMosaicImages(app);
    app.ShowOtherDepthsCheckBox.ValueChangedFcn=@(~,~)wpRefreshMosaicImages(app);
    app.ViewZEditField.ValueChangedFcn=@(source,~)setDepth(app,source.Value);
    app.ViewZSlider.ValueChangedFcn=@(source,~)setDepth(app,source.Value);
end

function setDepth(app,value)
    limits=app.ViewZSlider.Limits;
    app.ViewZSlider.Limits=[min(limits(1),value) max(limits(2),value)];
    app.ViewZEditField.Value=value; app.ViewZSlider.Value=value;
    wpRefreshMosaicImages(app);
end
