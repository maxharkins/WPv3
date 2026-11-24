function moveId = moveStage(hWP, globalDest, varargin)
% Submit XY asynchronously. Returns a request ID, never an assumed position.
% Z remains under its separate ScanImage path. No Arduino scaling/inversion.
    validateattributes(globalDest,{'numeric'},{'vector','real','finite'});
    if numel(globalDest) < 2
        error('WPStage:Destination','Destination must contain X and Y in micrometres.');
    end
    client = wpGetStageClient(hWP);
    forScan = ~isempty(varargin) && isequal(varargin{1},true);
    if isequal(getappdata(hWP.UIFigure,'WPStageScanActive'),true) && ~forScan
        error('WPStage:ScanActive','Manual XY moves are disabled during a WP scan. Stop the scan first.');
    end
    moveId = client.moveAbsolute(globalDest(1:2),hWP.Settings.StageSettle_ms);
end
