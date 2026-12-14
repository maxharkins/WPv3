function cleanupSceneSlices(hWP)
    if ~isempty(hWP.hScene) && isvalid(hWP.hScene)
        hWP.hScene.cleanupSlices();
    end
end
