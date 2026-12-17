function [enabled,reason]=wpScanStartAvailability(app)
% Explain the same prerequisites used by the Start button without hardware IO.
    enabled=false;
    if isappdata(app.UIFigure,'WPScanRunning') && getappdata(app.UIFigure,'WPScanRunning')
        reason='A scan is already running. Cancel it before starting another.';
        return;
    end
    plan=app.hScanPlan;
    if ~isstruct(plan) || ~isscalar(plan) || ~isfield(plan,'Execution')
        reason='Select an object and click Slice to prepare its scan plan.';
        return;
    end
    if ~wpScanPlanMatchesSelection(app)
        reason='Select the object used to create this scan plan, or click Slice for the current object.';
        return;
    end
    if ~app.Stage.IsReady
        state=app.Stage.State;
        if ~state.SettingsValid
            reason=['The XY worker has not validated its motion settings. Check its software limits, ' ...
                'verified travel limits and position feedback configuration. Ready/Idle alone does not enable scanning.'];
            return;
        end
        if ~isempty(state.ActiveMoveID)
            reason=['The XY worker still reports an active move: ' char(state.ActiveMoveID) '.'];
            return;
        end
        try
            app.Stage.assertReady();
        catch err
            reason=err.message;
            return;
        end
        reason='The XY stage is not ready. Open the stage controls to check its status.';
        return;
    end
    enabled=true;
    reason='Run the selected object''s sliced plan with synchronized XY and beam playback.';
end
