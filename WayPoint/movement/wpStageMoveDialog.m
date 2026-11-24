function moveId = wpStageMoveDialog(app)
% Separate absolute target entry from the reported-position readout.
    moveId='';
    if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true)
        error('WPStage:ScanActive','Manual XY moves are disabled during a WP scan.');
    end
    client=wpGetStageClient(app);
    client.assertReady();
    xy=client.Latest.reported_xy_um;
    answer=inputdlg({'X (um)','Y (um)'},'Move XY stage',1, ...
        {sprintf('%.3f',xy(1)),sprintf('%.3f',xy(2))});
    if isempty(answer), return; end
    target=[str2double(answer{1}),str2double(answer{2})];
    validateattributes(target,{'numeric'},{'real','finite','numel',2});
    moveId=movementRequest(app,'stage',target);
end
