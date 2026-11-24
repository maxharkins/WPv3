function moveId = goToStagePath(hWP, stagePath, pathIdx, varargin)
    globalDest = stagePath(pathIdx, :);
    moveId = movementRequest(hWP, 'stage', globalDest, varargin{:});
end
