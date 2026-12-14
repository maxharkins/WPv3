function objects = readImportObjects(filePath)
    % ------------------------------------------------------------
    % Dispatch by file type
    % ------------------------------------------------------------
    [~, ~, ext] = fileparts(filePath);
    objects = {};
    switch lower(ext)
        case '.stl'
            data = parseSTLFile(filePath);
            data = applyScaleRotateAndCenter(data);
            if isempty(data), return; end
            object = createImportObject('mesh', filePath);
            object.Points = data.xyz;
            object.Faces = data.faces;
            objects = {object};

        case '.txt'
            if isScanPathTXT(filePath)
                [points, paths, travel] = readImportScanPaths(filePath);
                kind = 'scanpath';
            else
                data = parseTXTFile(filePath);
                points = data.raw;
                kind = 'pointcloud';
            end
            validateattributes(points, {'numeric'}, {'2d','real','finite','nonempty'});
            if ~ismember(size(points,2), [2 3])
                error('WPImport:Coordinates', 'TXT coordinates must have two or three columns.');
            end

            % ------------------------------------------------------------
            % Only 3D coordinates need scale and rotation
            % ------------------------------------------------------------
            if size(points,2) == 3 && range(points(:,3)) > 0
                data = applyScaleRotateAndCenter(struct('raw', points));
                if isempty(data), return; end
                points = data.raw;
            elseif size(points,2) == 2
                points(:,3) = 0;
            end
            object = createImportObject(kind, filePath);
            object.Points = points;
            if strcmp(kind, 'scanpath')
                % Keep layer breaks and travel flags after transforming points.
                counts = cellfun(@(p)size(p,1), paths);
                object.Paths = mat2cell(points, counts, 3);
                object.Travel = travel;
            end
            objects = {object};

        case '.svg'
            objects = readImportSVG(filePath);

        case {'.png','.tif','.tiff','.jpg','.jpeg','.bmp','.gif'}
            objects = readImportImage(filePath);

        otherwise
            error('WPImport:FileType', 'Unsupported file type: %s', ext);
    end
end
