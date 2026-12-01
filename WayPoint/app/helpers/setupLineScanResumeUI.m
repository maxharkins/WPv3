function setupLineScanResumeUI(app)
% Use the unused grid cell beside Clear; no .mlapp property/schema edits.
    if ~isprop(app,'Arbitrary_Line_Scan_Grid')||~isgraphics(app.UIFigure),return;end
    button=getappdata(app.UIFigure,'WPLineScanResumeButton');
    if isempty(button)||~isgraphics(button)
        button=uibutton(app.Arbitrary_Line_Scan_Grid,'Text','Resume scan', ...
            'Tag','WPLineScanResume','Enable','off', ...
            'ButtonPushedFcn',@(~,~)handleStartLineScans(app,'resume'));
        button.Layout.Row=4;button.Layout.Column=1;
        setappdata(app.UIFigure,'WPLineScanResumeButton',button);
    end
    wpUpdateLineScanResumeUI(app);
end
