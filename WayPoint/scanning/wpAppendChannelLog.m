function wpAppendChannelLog(file,events)
% One append per exposure boundary. Each line can be read independently.
    if isempty(events),return;end
    lines=cellfun(@jsonencode,events,'UniformOutput',false);
    payload=unicode2native([strjoin(lines,newline) newline],'UTF-8');
    [fid,message]=fopen(file,'ab');
    if fid<0,error('WPChannel:Log','Could not open run log: %s',message);end
    guard=onCleanup(@()fclose(fid));
    if fwrite(fid,payload,'uint8')~=numel(payload)
        error('WPChannel:Log','Could not append a complete run log batch.');
    end
end
