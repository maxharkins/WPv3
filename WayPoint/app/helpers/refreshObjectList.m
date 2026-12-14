function refreshObjectList(hWP, selectedIndex)
    % ------------------------------------------------------------
    % Keep list numbering equal to the current object index
    % ------------------------------------------------------------
    list = hWP.ObjectListBox;
    if nargin < 2
        if isappdata(list, 'WPSelectedObjectID')
            selectedIndex = selectedSceneObjectIndex(hWP);
        else
            selectedIndex = list.Value;
        end
    end
    objects = {};
    if ~isempty(hWP.hScene)
        objects = hWP.hScene.hObjects;
    end
    count = numel(objects);
    labels = cell(1,count);
    for i = 1:count
        labels{i} = sprintf('%d. %s', i, objects{i}.Name);
    end
    list.ItemsData = [];
    list.Items = labels;
    list.ItemsData = 1:count;
    selected = isnumeric(selectedIndex) && isscalar(selectedIndex) && ...
        isfinite(selectedIndex) && selectedIndex == fix(selectedIndex) && ...
        selectedIndex >= 1 && selectedIndex <= count;
    if selected
        list.Value = selectedIndex;
        setappdata(list, 'WPSelectedObjectID', hWP.hScene.objectID(selectedIndex));
    else
        list.Value = {};
        setappdata(list, 'WPSelectedObjectID', '');
    end
    refreshSelectedObjectSettings(hWP);
    item = findall(list.ContextMenu, 'Tag', 'WPDuplicateObject');
    if ~isempty(item)
        if selected, item.Enable = 'on'; else, item.Enable = 'off'; end
    end
    updateAction(hWP.UIFigure, 'WPMoveObjectUp', selected && selectedIndex > 1);
    updateAction(hWP.UIFigure, 'WPMoveObjectDown', selected && selectedIndex < count);
    updateAction(hWP.UIFigure, 'WPClearObjectSelection', selected);
end

function updateAction(figure, tag, enabled)
    controls = findall(figure, 'Tag', tag);
    for i = 1:numel(controls)
        if enabled, controls(i).Enable = 'on'; else, controls(i).Enable = 'off'; end
    end
end
