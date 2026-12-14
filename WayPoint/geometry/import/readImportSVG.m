function objects = readImportSVG(filePath)
    objects = {};
    % ------------------------------------------------------------
    % Read Main designer SVG outlines
    % ------------------------------------------------------------
    outlines = wpReadDesignSVG(filePath);
    answer = inputdlg({'Width (µm)'}, 'SVG size', 1, {'100'});
    if isempty(answer), return; end
    width = str2double(answer{1});
    validateattributes(width, {'numeric'}, {'scalar','finite','positive'});
    allPoints = vertcat(outlines{:});
    lo = min(allPoints,[],1);
    hi = max(allPoints,[],1);
    span = hi(1)-lo(1);
    if span <= 0
        error('WPImport:SVG', 'SVG must have nonzero width.');
    end

    % ------------------------------------------------------------
    % Keep 2D outlines flat at local Z = 0
    % ------------------------------------------------------------
    for i = 1:numel(outlines)
        xy = (outlines{i}-(lo+hi)/2)*width/span;
        xy(:,2) = -xy(:,2);
        object = createImportObject('polygon', filePath);
        object.Name = sprintf('%s %d', object.Name, i);
        object.Polygon = polyshape(xy(:,1), xy(:,2), 'Simplify', true);
        if area(object.Polygon) <= 0
            error('WPImport:SVG', 'SVG outline must have positive area.');
        end
        object.ZRange = [0 0];
        objects{end+1,1} = object; %#ok<AGROW>
    end
end
