function testStageLocalToScanXY()
% An asymmetric stage path must hit the same raw image pixels after playback.
    stageXY=[-70 120;30 90;50 -40;-10 -80];
    scanXY=wpStageLocalToScanXY(stageXY);
    assert(isequal(scanXY,[-70 -120;30 -90;50 40;-10 80]));
    % Design image placement: columns +X, rows -Y. Scanner: columns +X, rows +Y.
    stagePerPixel=[1.2 -1.2];
    imagePixels=stageXY./stagePerPixel;
    playbackPixels=scanXY./abs(stagePerPixel);
    assert(max(abs(imagePixels-playbackPixels),[],'all')<1e-12);
    assert(max(abs(vecnorm(diff(stageXY),2,2)-vecnorm(diff(scanXY),2,2)))<1e-12);
    assert(isequal(wpStageLocalToScanXY(scanXY),stageXY));
    fprintf('testStageLocalToScanXY passed\n');
end
