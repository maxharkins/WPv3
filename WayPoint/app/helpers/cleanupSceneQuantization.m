function cleanupSceneQuantization(hWP)
    if ~isempty(hWP.hScene) && isvalid(hWP.hScene)
        hWP.hScene.cleanupQuantizations();
    end
end
