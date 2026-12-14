function header = readPackedQuantizationMasks(filePath, consumeTile)
% Read native wpslicer metadata, optionally streaming packed tile batches.
% consumeTile(tile, words) receives uint32 words shaped [word, row, layer].
% tile.OriginPixel is zero-based [x y z]. Bit 1 is the lowest X sample.
% Without a callback, only the header is read; masks stay on disk.

    % ------------------------------------------------------------
    % Open the little-endian packed mask file
    % ------------------------------------------------------------
    fid = fopen(filePath, 'r', 'ieee-le');
    if fid == -1
        error('WPQuantizer:File', 'Cannot open mask file: %s', filePath);
    end
    cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
    magic = char(fread(fid, 8, '*uint8').');
    if strcmp(magic, 'WPSRECT1')
        error('WPQuantizer:Format', 'This file contains rectangles. Read it with readQuantizedRectangles.');
    end
    if ~strcmp(magic, 'WPSMASK1')
        error('WPQuantizer:Format', 'Not a WayPoint packed mask file.');
    end
    version = fread(fid, 2, '*uint32');
    dimensions = fread(fid, 5, '*uint64');
    geometry = fread(fid, 5, '*double');
    if numel(version) ~= 2 || version(1) ~= 1 || version(2) ~= 0 || ...
            numel(dimensions) ~= 5 || any(dimensions == 0) || ...
            numel(geometry) ~= 5 || any(~isfinite(geometry)) || any(geometry(4:5) <= 0)
        error('WPQuantizer:Header', 'Invalid or unsupported mask header.');
    end
    header = struct('Size', dimensions(1:3).', ...
        'TileSize', dimensions(4), 'BatchSize', dimensions(5), ...
        'Origin_um', geometry(1:3).', ...
        'XYSpacing_um', geometry(4), 'ZSpacing_um', geometry(5));
    if nargin < 2
        return;
    end
    validateattributes(consumeTile, {'function_handle'}, {'scalar'});
    dataStart = ftell(fid);
    fseek(fid, 0, 'eof');
    fileSize = ftell(fid);
    fseek(fid, dataStart, 'bof');

    % ------------------------------------------------------------
    % Stream batches without allocating a complete volume
    % ------------------------------------------------------------
    expectedOrigin = zeros(3,1,'uint64');
    while ftell(fid) < fileSize
        record = fread(fid, 7, '*uint64');
        if numel(record) ~= 7
            error('WPQuantizer:Truncated', 'Incomplete tile header.');
        end
        origin = record(1:3);
        extent = record(4:6);
        if any(extent == 0) || any(origin >= dimensions(1:3)) || ...
                any(extent > dimensions(1:3)-origin) || ...
                any(extent(1:2) > header.TileSize) || extent(3) > header.BatchSize || ...
                record(7) ~= idivide(extent(1)-1, uint64(32))+1
            error('WPQuantizer:Tile', 'Invalid tile dimensions.');
        end
        expectedExtent = min([header.TileSize; header.TileSize; header.BatchSize], ...
            dimensions(1:3)-expectedOrigin);
        if ~isequal(origin, expectedOrigin) || ~isequal(extent, expectedExtent)
            error('WPQuantizer:TileOrder', 'Missing, duplicated, or out-of-order tile batch.');
        end
        count = double(record(7))*double(extent(2))*double(extent(3));
        if count > flintmax || count*4 > fileSize-ftell(fid)
            error('WPQuantizer:Truncated', 'Incomplete or oversized tile payload.');
        end
        words = fread(fid, count, '*uint32');
        if numel(words) ~= count
            error('WPQuantizer:Truncated', 'Incomplete tile payload.');
        end
        words = reshape(words, double([record(7), extent(2), extent(3)]));
        tile = struct('OriginPixel', origin.', 'Size', extent.');
        consumeTile(tile, words);
        expectedOrigin(1) = expectedOrigin(1)+extent(1);
        if expectedOrigin(1) == header.Size(1)
            expectedOrigin(1) = 0;
            expectedOrigin(2) = expectedOrigin(2)+extent(2);
            if expectedOrigin(2) == header.Size(2)
                expectedOrigin(2) = 0;
                expectedOrigin(3) = expectedOrigin(3)+extent(3);
            end
        end
    end
    if expectedOrigin(3) ~= header.Size(3)
        error('WPQuantizer:Truncated', 'Mask file does not contain the complete volume.');
    end
end
