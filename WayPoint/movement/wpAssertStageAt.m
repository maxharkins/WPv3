function wpAssertStageAt(app,xy)
% Recheck the confirmed tile at finite acquisition boundaries, never by serial.
    client = wpGetStageClient(app);
    try
        client.waitForFresh(10,@()app.isCancelled);
        client.assertReady();
        target=xy(1:2);
        if any(abs(client.Latest.reported_xy_um(:)-target(:)) > 2)
            error('WPStage:PositionChanged','Stage moved away from the confirmed tile; scan aborted.');
        end
    catch ME
        try client.stop(); catch, end
        rethrow(ME);
    end
end
