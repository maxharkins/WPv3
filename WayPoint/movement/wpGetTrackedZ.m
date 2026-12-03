function z=wpGetTrackedZ(app)
% Compatibility name: authoritative Z is ScanImage's ZEROED sample frame.
    motors=app.hSI.hMotors;
    % ScanImage Motors.queryPosition takes no arguments. It refreshes the
    % motor positions; samplePosition then applies the zeroed sample frame.
    motors.queryPosition();
    % ScanImage can retain the last coordinate transform after a motor fault.
    if isprop(motors,'hMotorXYZ')
        zMotor = motors.hMotorXYZ{3};
        if isa(zMotor,'waypointz.Scientifica')
            try
                zMotor.requirePosition();
            catch ME
                app.hStage.Position(3)=NaN;
                rethrow(ME);
            end
        end
    end
    position=motors.samplePosition;
    if numel(position)<3 || ~isfinite(position(3))
        app.hStage.Position(3)=NaN;
        error('WPStage:UnknownZ','ScanImage zeroed sample Z readback is unknown.');
    end
    z=double(position(3));
    app.hStage.Position(3)=z;
end
