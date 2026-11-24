function handleVolumeDone(src,event)
    hWP = src.hWP;
    hWP.hSI.abort();
    error('WPStage:LegacyVolumeSequencing', ...
        'Volume-driven stage moves are disabled. Use wpRunStageGrabs.');
end
