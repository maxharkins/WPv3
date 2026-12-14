function object = createImportObject(kind, filePath)
    % ------------------------------------------------------------
    % Create an object using the scene's shared defaults
    % ------------------------------------------------------------
    [~, name, ext] = fileparts(filePath);
    object = WPScene.createObject(kind, [name ext], 'SourcePath', char(filePath));
end
