function moveId = moveStage(hWP, globalDest, varargin)
% Submit XY asynchronously. Returns a request ID, never an assumed position.
% Z remains under its separate ScanImage path. No Arduino scaling/inversion.
% Mosaics can pass their checkpoint writer after the forScan argument.
    trace=@(~)[];
    if numel(varargin)>=2,trace=varargin{2};end
    trace('mosaic_move_validate_begin');
    validateattributes(globalDest,{'numeric'},{'vector','real','finite'});
    if numel(globalDest) < 2
        error('WPStage:Destination','Destination must contain X and Y in micrometres.');
    end
    trace('mosaic_move_client_lookup_begin');
    client = wpGetStageClient(hWP);
    trace('mosaic_move_scan_guard_begin');
    forScan = ~isempty(varargin) && isequal(varargin{1},true);
    if isequal(getappdata(hWP.UIFigure,'WPStageScanActive'),true) && ~forScan
        error('WPStage:ScanActive','Manual XY moves are disabled during a WP scan. Stop the scan first.');
    end
    xy=globalDest(1:2);
    trace('mosaic_move_settings_read_begin');
    settleMs=hWP.Settings.StageSettle_ms;
    trace('mosaic_move_client_submit_begin');
    if numel(varargin)>=2
        moveId = client.moveAbsolute(xy,settleMs,trace);
    else
        moveId = client.moveAbsolute(xy,settleMs);
    end
end
