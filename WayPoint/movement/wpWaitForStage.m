function state = wpWaitForStage(app,moveId)
% Gate acquisition on a specific move, independently of display ticks.
    client = wpGetStageClient(app);
    state = client.waitForMove(moveId,35,@()cancelled(app));
    app.hStage.Position(1:2) = state.reported_xy_um(:).';
end
function tf = cancelled(app)
    tf = ~isvalid(app);
    if ~tf && isprop(app,'isCancelled'), tf = app.isCancelled; end
end
