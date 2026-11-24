function requestId = wpStopStage(app)
% Exposed for WP controls and the MATLAB command window; no UI timer involved.
    client = wpGetStageClient(app);
    requestId = client.stop();
end
