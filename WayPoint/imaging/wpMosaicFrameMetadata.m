function metadata=wpMosaicFrameMetadata(description,positions,framesPerSlice,numSlices)
% Native frameNumbers counts frames across the GRAB, including slow-Z slices.
    token=regexp(description,'frameNumbers["\s]*[:=]\s*(\d+)','tokens','once');
    if isempty(token),error('WPImaging:FrameMapping','TIFF has no native frameNumbers; refusing to guess XYZ.');end
    frame=str2double(token{1});
    volume=floor((frame-1)/(numSlices*framesPerSlice))+1;
    slice=floor(mod(frame-1,numSlices*framesPerSlice)/framesPerSlice)+1;
    if frame<1||volume>size(positions,1)||isempty(positions{volume,slice})
        error('WPImaging:FrameMapping','No completed slice position for native frame %d.',frame);
    end
    metadata=positions{volume,slice};metadata.frame_number=frame;
end
