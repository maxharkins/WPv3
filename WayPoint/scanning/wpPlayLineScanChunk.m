function elapsed=wpPlayLineScanChunk(chunk,hX,hY,PDT,waist,beam,power)
% Hardware adapter; checkpoint logic lives outside this function.
    xy=flipud(chunk.xy+[-55 16]);
    if chunk.isTravel,power=0;end
    started=tic;
    playPreexistingPathSIStyle(hX,hY,xy(:,1),xy(:,2),PDT, ...
        'BeamWaistDiameter_um',waist,'BeamHandle',beam,'PowerFrac',power, ...
        'BlankSharpTurns',true,'TurnBlank_s',.02e-3, ...
        'LeadIn_s',0,'TailOut_s',0,'AllowUnsyncedBeam',true);
    elapsed=toc(started);
end
