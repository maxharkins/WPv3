function [x, y] = microns2zoom(fovMicronsX, fovMicronsY)
    if nargin < 2 || isempty(fovMicronsY)
        fovMicronsY = fovMicronsX;
    end

    x = zoom2microns(1) ./ fovMicronsX;
    y = zoom2microns(1) ./ fovMicronsY;
end
