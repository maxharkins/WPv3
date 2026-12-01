function wpAssertStageAt(app,xy)
% Recheck the confirmed tile at finite acquisition boundaries, never by serial.
    client = wpGetStageClient(app);
    try
        client.waitForFresh(10,@()app.isCancelled);
        client.assertReady();
        state=client.Latest;
        planned=xy(1:2); target=wpStageReadbackTarget(planned,state);
        actual=state.reported_xy_um(:);
        if numel(actual)~=2 || any(~isfinite(actual))
            error('WPStage:PositionChanged','Stage XY readback is invalid; scan aborted.');
        end
        delta=actual-target;
        % Ignore representation noise only, not additional physical movement.
        numericalSlack=16*eps(max([1;abs(actual);abs(target)]));
        if any(abs(delta) > 2+numericalSlack)
            error('WPStage:PositionChanged', ...
                ['Stage XY no longer matches the confirmed tile; scan aborted. ' ...
                 'Planned=[%.12g %.12g], controller target=[%.12g %.12g], ' ...
                 'reported=[%.12g %.12g], delta=[%.12g %.12g] um; tolerance=2 um.'], ...
                planned(1),planned(2),target(1),target(2),actual(1),actual(2),delta(1),delta(2));
        end
    catch ME
        try client.stop(); catch, end
        rethrow(ME);
    end
end
