function z=wpGetTrackedZ(app)
% Compatibility name: authoritative Z is ScanImage's ZEROED sample frame.
    motors=app.hSI.hMotors;
    % ScanImage Motors.queryPosition takes no arguments. It refreshes the
    % motor positions; samplePosition then applies the zeroed sample frame.
    motors.queryPosition();
    position=motors.samplePosition;
    if numel(position)<3 || ~isfinite(position(3))
        app.hStage.Position(3)=NaN;
        error('WPStage:UnknownZ','ScanImage zeroed sample Z readback is unknown.');
    end
    z=double(position(3));
    app.hStage.Position(3)=z;
end
