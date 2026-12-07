function xy=wpStageLocalToScanXY(xy)
% Tile-local stage coordinates to centered scanner/image coordinates.
% Raw image columns increase with stage X; rows increase against stage Y.
% Scanner Y follows raw image rows, so stage Y must change sign once.
    validateattributes(xy,{'numeric'},{'2d','ncols',2,'real','finite'});
    xy(:,2)=-xy(:,2);
end
