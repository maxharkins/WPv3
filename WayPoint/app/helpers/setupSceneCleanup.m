function setupSceneCleanup(hWP)
    % ------------------------------------------------------------
    % Clean scene jobs even when hWP remains in the base workspace
    % ------------------------------------------------------------
    if ~isappdata(hWP.UIFigure, 'WPSceneCleanupListener')
        listener = addlistener(hWP.UIFigure, 'ObjectBeingDestroyed', ...
            @(~,~) cleanupSceneSlices(hWP));
        setappdata(hWP.UIFigure, 'WPSceneCleanupListener', listener);
    end
end
