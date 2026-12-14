function index = selectedSceneObjectIndex(hWP)
    % ------------------------------------------------------------
    % Resolve selection by identity rather than a possibly changed index
    % ------------------------------------------------------------
    index = [];
    if isempty(hWP.hScene), return; end
    list = hWP.ObjectListBox;
    if isappdata(list, 'WPSelectedObjectID')
        index = hWP.hScene.objectIndex(getappdata(list, 'WPSelectedObjectID'));
    end
end
