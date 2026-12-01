function [x, y] = zoom2microns(zoomFactor)
    % Micrometer calibration, 2026-11-24: mean(zoom .* measured FOV).
    % 2048-pixel images at zoom [1 1.3 2 4 8 16].
    x = 820.10716804 ./ zoomFactor;
    y = x;
end
