function index = duplicateSceneObject(hWP, sourceIndex)
    % ------------------------------------------------------------
    % Duplicate the selected object and select the new copy
    % ------------------------------------------------------------
    index = [];
    if nargin < 2
        sourceIndex = selectedSceneObjectIndex(hWP);
    end
    if isempty(sourceIndex) || isempty(hWP.hScene)
        return;
    end
    index = hWP.hScene.duplicateObject(sourceIndex);
    refreshObjectList(hWP, index);
    refreshPlot(hWP);
end
