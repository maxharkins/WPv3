function id=moveStage(app,xy)
% Move scene/user XY only. Z is never part of the XY destination.
    wpAssertManualMotionAllowed(app);
    validateattributes(xy,{'numeric'},{'real','vector','finite','numel',2});
    stage=wpRequireStage(app);
    id=stage.moveTo(reshape(double(xy),1,2)+stage.ZeroOffset);
end
