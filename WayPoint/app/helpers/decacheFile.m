function decacheFile(filePath)

    % ------------------------------------------------------------
    % Delete temporary file if it still exists
    % ------------------------------------------------------------
    if isfile(filePath)
        delete(filePath);
    end

end