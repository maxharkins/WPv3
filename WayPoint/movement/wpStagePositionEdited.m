function wpStagePositionEdited(app,text)
% User commits an absolute XY request; measured position remains separate.
    setappdata(app.UIFigure,'WPStagePositionEditing',false);
    number='([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)';
    tokens=regexp(text,['^\s*X\s*' number '\s+Y\s*' number '(?:\s+um)?(?:\s*\|.*)?\s*$'],'tokens','once');
    if isempty(tokens)
        tokens=regexp(text,['^\s*\(?\s*' number '\s*[, ]\s*' number '\s*\)?\s*$'],'tokens','once');
    end
    try
        if isempty(tokens), error('WPStage:Input','Enter X and Y, for example (8356,-8839).'); end
        target=[str2double(tokens{1}),str2double(tokens{2})];
        movementRequest(app,'stage',target);
    catch ME
        uialert(app.UIFigure,ME.message,'XY movement');
    end
end
