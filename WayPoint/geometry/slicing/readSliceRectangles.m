function header = readSliceRectangles(filePath, consumeLayer)
% Read native rectangle slices, optionally streaming one layer at a time.
% consumeLayer(layer, rectangles) receives Nx4 uint64:
% [x_start_pixel, y_start_pixel, width_pixels, height_pixels], zero-based.
% layer.Index is zero-based; layer.Z_um is the physical sampling plane.

    % ------------------------------------------------------------
    % Read the rectangle format header (little-endian)
    % ------------------------------------------------------------
    fid = fopen(filePath, 'r', 'ieee-le');
    if fid == -1
        error('WPSlicer:File', 'Cannot open rectangle file: %s', filePath);
    end
    cleanup = onCleanup(@() fclose(fid)); %#ok<NASGU>
    magic = char(fread(fid, 8, '*uint8').');
    if ~strcmp(magic, 'WPSRECT1')
        error('WPSlicer:Format', 'Expected rectangle slices (WPSRECT1). Use readPackedSliceMasks for old mask files.');
    end
    version = fread(fid, 2, '*uint32');
    dimensions = fread(fid, 3, '*uint64');
    geometry = fread(fid, 5, '*double');
    if numel(version) ~= 2 || version(1) ~= 1 || version(2) ~= 0 || ...
            numel(dimensions) ~= 3 || any(dimensions == 0) || ...
            any(dimensions > uint64(2^52)) || numel(geometry) ~= 5 || ...
            any(~isfinite(geometry)) || any(geometry(4:5) <= 0)
        error('WPSlicer:Header', 'Invalid rectangle header.');
    end
    header = struct('Format', 'rectangles', 'Size', dimensions.', ...
        'Origin_um', geometry(1:3).', ...
        'XYSpacing_um', geometry(4), 'ZSpacing_um', geometry(5));
    if nargin < 2, return; end
    validateattributes(consumeLayer, {'function_handle'}, {'scalar'});
    dataStart = ftell(fid);
    fseek(fid, 0, 'eof');fileSize = ftell(fid);
    fseek(fid, dataStart, 'bof');

    % ------------------------------------------------------------
    % Stream ordered layers without allocating a binary volume
    % ------------------------------------------------------------
    for z = 0:double(dimensions(3))-1
        record = fread(fid, 2, '*uint64');
        if numel(record) ~= 2 || record(1) ~= uint64(z)
            error('WPSlicer:Layer', 'Missing, truncated, or out-of-order rectangle layer.');
        end
        count = double(record(2));
        if count > flintmax/4 || count*32 > fileSize-ftell(fid)
            error('WPSlicer:Truncated', 'Incomplete rectangle payload.');
        end
        if count == 0
            rectangles = zeros(0,4,'uint64');
        else
            rectangles = fread(fid, [4 count], '*uint64').';
        end
        if size(rectangles,1) ~= count
            error('WPSlicer:Truncated', 'Incomplete rectangle payload.');
        end
        if any(rectangles(:,3:4) == 0, 'all') || ...
                any(rectangles(:,1) >= dimensions(1)) || any(rectangles(:,2) >= dimensions(2)) || ...
                any(rectangles(:,3) > dimensions(1)-rectangles(:,1)) || ...
                any(rectangles(:,4) > dimensions(2)-rectangles(:,2))
            error('WPSlicer:Rectangle', 'Rectangle lies outside the sampling grid.');
        end
        layer = struct('Index', uint64(z), ...
            'Z_um', header.Origin_um(3)+(z+.5)*header.ZSpacing_um);
        consumeLayer(layer, rectangles);
    end
    if ftell(fid) ~= fileSize
        error('WPSlicer:TrailingData', 'Unexpected trailing data after the final layer.');
    end
end
