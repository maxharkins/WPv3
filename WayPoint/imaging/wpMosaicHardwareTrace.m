function wpMosaicHardwareTrace(event,data)
% Synchronous checkpoints outside the DAQ event sink. Close each entry
% immediately so a native MATLAB crash leaves the latest completed write.
    persistent path sequence clock
    if nargin<2,data=struct();end
    if strcmp(event,'configure')
        path=char(data);sequence=0;clock=tic;return;
    end
    if strcmp(event,'start_design_session')
        if isempty(path)
            repo=fileparts(fileparts(mfilename('fullpath')));
            stamp=char(datetime('now','Format','yyyyMMdd-HHmmss-SSS'));
            root=fullfile(repo,'build','crash-capture',sprintf('%s-design-%d',stamp,feature('getpid')));
            [ok,message]=mkdir(root);
            if ~ok
                warning('WPDesign:TraceDirectory','Could not create crash log directory: %s',message);
                return;
            end
            path=fullfile(root,'checkpoints.jsonl');
            sequence=0;clock=tic;
            fprintf('WayPoint Design crash log: %s\n',path);
        end
        data.pid=feature('getpid');
        data.matlabVersion=version;
    end
    if isempty(path),return;end
    fid=fopen(path,'a');if fid<0,return;end
    guard=onCleanup(@()fclose(fid));
    sequence=sequence+1;
    entry=struct('time',char(datetime('now','Format','yyyy-MM-dd HH:mm:ss.SSS')), ...
        'sequence',sequence,'elapsed_ms',1000*toc(clock),'event',event,'data',data);
    fprintf(fid,'%s\n',jsonencode(entry));
end
