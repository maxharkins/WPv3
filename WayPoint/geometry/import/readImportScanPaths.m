function [points, paths, travel] = readImportScanPaths(filePath)
    % ------------------------------------------------------------
    % Read exported tile and Z-layer blocks without legacy app state
    % ------------------------------------------------------------
    lines = splitlines(string(fileread(filePath)));
    paths = {};
    travel = {};
    stage = [0 0];
    z = 0;
    active = false;
    block = zeros(0,3);
    flags = false(0,1);
    for i = 1:numel(lines)
        line = strtrim(lines(i));
        if startsWith(line, '--- Tile') || startsWith(line, 'Z-Index:') || strlength(line) == 0
            finishBlock();
            if strlength(line) > 0
                active = startsWith(line, 'Z-Index:');
            end
            if startsWith(line, '--- Tile'), stage = [0 0]; z = 0; end
            if active, z = 0; end
        elseif startsWith(line, 'Stage-Position:')
            values = sscanf(char(extractAfter(line, ':')), '%f');
            if numel(values) ~= 3 || any(~isfinite(values))
                error('WPImport:ScanPath', 'Invalid stage position.');
            end
            stage = values(1:2).';
        elseif startsWith(line, 'Z-Level:')
            z = str2double(extractAfter(line, ':'));
            validateattributes(z, {'numeric'}, {'scalar','finite'});
        elseif active && ~strcmpi(line, 'Empty')
            values = sscanf(char(line), '%f').';
            if ~ismember(numel(values), [2 3 4]) || any(~isfinite(values))
                error('WPImport:ScanPath', 'Malformed coordinate line: %s', line);
            end
            if numel(values) == 2, values(3) = z; end
            block(end+1,:) = [values(1:2)+stage values(3)]; %#ok<AGROW>
            flags(end+1,1) = numel(values) == 4 && logical(values(4)); %#ok<AGROW>
        end
    end
    finishBlock();
    points = vertcat(paths{:});
    if isempty(points)
        error('WPImport:ScanPath', 'Scan-path file contained no coordinates.');
    end

    function finishBlock()
        if ~isempty(block)
            paths{end+1,1} = block;
            travel{end+1,1} = flags;
        end
        block = zeros(0,3);
        flags = false(0,1);
    end
end
