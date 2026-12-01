function metadata=wpMosaicFrameMetadata(description,positions,framesPerSlice,numSlices)
% ScanImage slow-Z restarts frameNumbers for each slice acquisition.
    token=regexp(description,'frameNumbers["\s]*[:=]\s*(\d+)','tokens','once');
    if isempty(token),error('WPImaging:FrameMapping','TIFF has no native frameNumbers; refusing to guess XYZ.');end
    frame=str2double(token{1});
    nativeFrame=frame;
    if nativeFrame<1,error('WPImaging:FrameMapping','Native frame number must be positive.');end
    acquisition=regexp(description,'acquisitionNumbers["\s]*[:=]\s*(\d+)','tokens','once');
    if ~isempty(acquisition)
        acquisition=str2double(acquisition{1});
        frame=(acquisition-1)*framesPerSlice+mod(nativeFrame-1,framesPerSlice)+1;
    end
    volume=floor((frame-1)/(numSlices*framesPerSlice))+1;
    slice=floor(mod(frame-1,numSlices*framesPerSlice)/framesPerSlice)+1;
    if frame<1||volume>size(positions,1)||isempty(positions{volume,slice})
        error('WPImaging:FrameMapping','No completed slice position for native frame %d.',frame);
    end
    metadata=positions{volume,slice};metadata.frame_number=frame;
    metadata.native_frame_number=nativeFrame;
    if ~isempty(acquisition),metadata.native_acquisition_number=acquisition;end
end
