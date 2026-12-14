function wpzfix()
% Reconnect the idle Z worker; no homing, position reset or motion commands.
    app=wpResolveStageApp();assert(strcmpi(app.hSI.acqState,'idle'));
    assert(~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true),'A scan is active.');
    motors=app.hSI.hMotors;resource=motors.hMotorXYZ{3};
    assert(isa(resource,'waypointz.Scientifica'));
    frame=motors.hCSSampleRelative.toParentAffine;limit=motors.hPtMaxZLimit;
    resource.reinit();resource.requirePosition();
    assert(isempty(resource.errorMsg),'Z recovery failed: %s',resource.errorMsg);
    assert(isequal(frame,motors.hCSSampleRelative.toParentAffine)&&isequal(limit,motors.hPtMaxZLimit), ...
        'Z recovery changed the coordinate frame or deepest limit.');
    fprintf('WP_Z_RECONNECTED: fresh readback; no movement commanded.\n');
    wplive();
end
