function index = moveSceneObject(hWP, direction)
    % ------------------------------------------------------------
    % Move the selected object up or down without changing its identity
    % ------------------------------------------------------------
    validateattributes(direction, {'numeric'}, {'scalar','real','finite','integer'});
    if ~ismember(direction, [-1 1])
        error('WPScene:MoveDirection', 'Direction must be -1 or 1.');
    end
    index = selectedSceneObjectIndex(hWP);
    if isempty(index), return; end
    target = index+direction;
    if target < 1 || target > numel(hWP.hScene.hObjects), return; end
    index = hWP.hScene.moveObject(index, target);
    refreshObjectList(hWP);
    refreshPlot(hWP);
end
