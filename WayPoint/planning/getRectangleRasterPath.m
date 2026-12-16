function [pathXY, info] = getRectangleRasterPath(rectangles, hatchSpacing, startXY, options)
%GETRECTANGLERASTERPATH Cornered serpentine rasters for ordered rectangles.
% rectangles: Nx4 [centerX centerY width height], in microns.
% pathXY: endpoint-only polyline in the same coordinate frame. All segments,
% including vertical turns and connections between rectangles, default laser ON.
% No smoothing, waveform sampling, hardware motion, or extra starting leg.
% Rectangle order is preserved; entry corner is chosen nearest the previous
% endpoint (or startXY). Default first entry is the minimum-X/minimum-Y corner
% of the first hatch line. Hatch lines share origin + (k+1/2)*hatchSpacing.
% Supply HatchOriginY in this coordinate frame to align all FOVs to one grid.
% A rectangle containing no grid line gets one midpoint line, never dropped.
% info.ConnectorSegmentIndices indexes segments pathXY(i,:) -> pathXY(i+1,:).
% ConnectorLengths_um measures only transitions between consecutive rectangles.
% JumpThreshold_um defaults to 5 µm; it affects preview highlighting.
% BlankBeamInLargeJumps marks connectors > JumpThreshold_um laser OFF in info.
    arguments
        rectangles {mustBeNumeric,mustBeReal}
        hatchSpacing (1,1) double {mustBeFinite,mustBePositive}
        startXY = []
        options.HatchOriginY (1,1) double {mustBeFinite} = 0
        options.JumpThreshold_um = []
        options.BlankBeamInLargeJumps (1,1) logical = false
    end
    threshold=options.JumpThreshold_um;
    if isempty(threshold),threshold=5;end
    validateattributes(threshold,{'numeric'},{'scalar','real','finite','nonnegative'});
    validateattributes(rectangles,{'single','double'},{'2d','ncols',4,'finite','nonsparse'});
    rectangles=double(rectangles);
    if any(rectangles(:,3:4)<=0,'all')
        error('WPRaster:Rectangles','Rectangle widths and heights must be positive.');
    end
    if ~isempty(startXY)
        validateattributes(startXY,{'numeric'},{'vector','numel',2,'real','finite','nonsparse'});
        startXY=reshape(double(startXY),1,2);
    end
    if exist('wpRectangleRasterNative','file')~=3
        error('WPRaster:NotBuilt','Build the native raster MEX in WayPoint/native/visitorder2d.');
    end
    [pathXY,counts,ranges,fallback]=wpRectangleRasterNative(rectangles,hatchSpacing,startXY,options.HatchOriginY);
    if nargout>=2
        connectors=ranges(1:end-1,2);
        delta=pathXY(connectors+1,:)-pathXY(connectors,:);
        lengths=hypot(delta(:,1),delta(:,2));
        laserOn=true(max(0,size(pathXY,1)-1),1);
        if options.BlankBeamInLargeJumps
            laserOn(connectors(lengths>threshold))=false;
        end
        info=struct('RowCounts',counts,'VertexRanges',ranges, ...
            'MidpointFallback',fallback,'HatchSpacing_um',hatchSpacing, ...
            'HatchOriginY_um',options.HatchOriginY, ...
            'ConnectorSegmentIndices',connectors, ...
            'ConnectorLengths_um',lengths, ...
            'JumpThreshold_um',threshold, ...
            'BlankBeamInLargeJumps',options.BlankBeamInLargeJumps, ...
            'LaserOn',laserOn);
    end
end
