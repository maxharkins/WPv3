function position=wpReadStagePosition(app)
% Scene/user XY plus independent ScanImage sample Z. Unknown values stay NaN.
    position=[NaN NaN NaN];
    if isappdata(app.UIFigure,'WPSimulatedStagePosition')
        position=getappdata(app.UIFigure,'WPSimulatedStagePosition');
        return
    end
    if isa(app.Stage,'VirtualStage') && isvalid(app.Stage)
        position(1:2)=app.Stage.UserPosition;
    end
    try
        z=app.hSI.hMotors.samplePosition(3);
        if isfinite(z), position(3)=z; end
    catch
    end
end
