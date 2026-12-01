function cancelled=wpExecuteLineScanChunks(checkpoint,tile,layer,chunks,ops)
% The actual playback boundary shared by hardware and fake-device tests.
    cancelled=false;checkpoint.select(tile,layer);
    try
        for c=checkpoint.DoneChunks{tile}(layer)+1:numel(chunks)
            if ops.cancelled(),checkpoint.cancel();cancelled=true;return;end
            ops.checkPosition(); % A failure here has delivered no exposure.
            checkpoint.beginChunk(tile,layer,c,~chunks(c).isTravel);
            elapsed=ops.play(chunks(c));
            checkpoint.completeChunk(tile,layer,c); % BEFORE UI/log callbacks.
            ops.after(c,elapsed);
        end
    catch err
        checkpoint.fail(err);rethrow(err);
    end
end
