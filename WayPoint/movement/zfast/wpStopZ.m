function wpStopZ(app)
% Stop only a coordinator already owned by this window; never open hardware.
    if isgraphics(app.UIFigure) && isappdata(app.UIFigure,'WPZController')
        z=getappdata(app.UIFigure,'WPZController');
        if ~isempty(z) && isvalid(z), z.stop(); end
    end
end
