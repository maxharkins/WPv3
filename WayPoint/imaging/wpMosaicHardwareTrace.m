function wpMosaicHardwareTrace(event,data)
% Optional synchronous checkpoints, called only outside the DAQ event sink.
    persistent path
    if nargin<2,data=struct();end
    if strcmp(event,'configure'),path=char(data);return;end
    if isempty(path),return;end
    fid=fopen(path,'a');if fid<0,return;end
    guard=onCleanup(@()fclose(fid));
    entry=struct('time',char(datetime('now','Format','yyyy-MM-dd HH:mm:ss.SSS')), ...
        'event',event,'data',data);
    fprintf(fid,'%s\n',jsonencode(entry));
end
