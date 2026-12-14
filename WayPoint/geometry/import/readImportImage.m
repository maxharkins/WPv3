function objects = readImportImage(filePath)
    objects = {};
    % ------------------------------------------------------------
    % Read image and physical size
    % ------------------------------------------------------------
    [data, map, alpha] = imread(filePath);
    if ~isempty(map)
        data = ind2rgb(data, map);
    end
    answer = inputdlg({'Width (µm)'}, 'Image size', 1, {'100'});
    if isempty(answer), return; end
    width = str2double(answer{1});
    validateattributes(width, {'numeric'}, {'scalar','finite','positive'});

    % ------------------------------------------------------------
    % Keep image data in the object collection
    % ------------------------------------------------------------
    object = createImportObject('image', filePath);
    object.Data = data;
    object.Alpha = alpha;
    object.XYZ = [0 0 0];
    object.FOV = [width width*size(data,1)/size(data,2)];
    object.ZRange = [0 0];
    objects = {object};
end
