function wpUpdateLineScanResumeUI(app)
    if ~isgraphics(app.UIFigure),return;end
    button=getappdata(app.UIFigure,'WPLineScanResumeButton');
    if isempty(button)||~isgraphics(button),return;end
    button.Enable='off';button.Text='Resume scan';button.Tooltip='No interrupted scan to resume.';
    cp=getappdata(app.UIFigure,'WPLineScanCheckpoint');
    if isempty(cp)||~isa(cp,'WPLineScanCheckpoint')||~isvalid(cp),return;end
    button.Tooltip=cp.ErrorMessage;
    if isequal(getappdata(app.UIFigure,'WPStageScanActive'),true),return;end
    if cp.canResume()
        button.Enable='on';
        button.Tooltip=sprintf('Re-confirm position and continue tile %d, layer %d, chunk %d. Completed exposures are skipped. %s', ...
            cp.Tile,cp.Layer,cp.Chunk,cp.ErrorMessage);
    elseif strcmp(cp.Status,'blocked')
        button.Text='Resume blocked';
    end
end
