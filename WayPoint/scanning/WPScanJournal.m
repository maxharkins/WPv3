classdef WPScanJournal < handle
% Durable exposure boundary journal. Pending exposure outcomes never auto-retry.
    properties (SetAccess=private)
        Folder
        State
    end
    properties (Access=private)
        Stream
    end
    methods
        function obj=WPScanJournal(folder)
            obj.Folder=folder;if ~isfolder(folder),mkdir(folder);end
            obj.State=struct('Phase','Preparing','Pending',false,'LastCompleted',[], ...
                'CompletedStrokes',0,'CompletedSegments',0,'Message','','Time','','StartedAt','','CurrentExposure',[]);
            file=fullfile(folder,'journal.jsonl');
            if isfile(file)
                lines=readlines(file,'EmptyLineRule','skip');
                for k=1:numel(lines)
                    try,obj.State=jsondecode(lines(k));catch,break;end
                end
            end
            obj.Stream=System.IO.FileStream(file,System.IO.FileMode.Append,System.IO.FileAccess.Write, ...
                System.IO.FileShare.Read,int32(4096),System.IO.FileOptions.WriteThrough);
        end
        function progress(obj,phase,message)
            obj.State.Phase=phase;obj.State.Message=message;obj.publish(false);
        end
        function checkpoint(obj,event,record)
            if strcmp(event,'exposure_started')
                obj.State.Pending=true;obj.State.Phase='Exposure pending';
                obj.State.CurrentExposure=record;
                if ~isfield(obj.State,'StartedAt')||isempty(obj.State.StartedAt),obj.State.StartedAt=char(datetime('now','Format',"yyyy-MM-dd'T'HH:mm:ss.SSS"));end
            elseif strcmp(event,'exposure_completed')
                obj.State.Pending=false;obj.State.LastCompleted=record;
                obj.State.CurrentExposure=[];
                obj.State.CompletedStrokes=record.completedStrokes;obj.State.CompletedSegments=record.completedSegments;
                obj.State.Phase='Running';
            elseif strcmp(event,'run_completed')
                obj.State.Pending=false;obj.State.Phase='Completed';
            elseif strcmp(event,'run_failed')
                obj.State.Phase='Failed';
            end
            obj.publish(true);
        end
        function resume=resumePoint(obj)
            assert(~obj.State.Pending,'WPScan:UncertainExposure', ...
                'The last exposure outcome is uncertain. Automatic repeat is blocked to prevent double dosing.');
            resume=obj.State.LastCompleted;
        end
        function close(obj)
            if ~isempty(obj.Stream),obj.Stream.Flush(true);obj.Stream.Dispose();obj.Stream=[];end
        end
    end
    methods (Access=private)
        function publish(obj,durable)
            obj.State.Time=char(datetime('now','Format',"yyyy-MM-dd'T'HH:mm:ss.SSS"));
            text=jsonencode(obj.State);bytes=unicode2native([text newline],'UTF-8');
            if durable
                obj.Stream.Write(bytes,int32(0),int32(numel(bytes)));obj.Stream.Flush(true);
            end
            file=fullfile(obj.Folder,'status.json');fid=fopen(file,'w');
            assert(fid>0,'WPScan:JournalWrite','Cannot write scan status checkpoint');
            guard=onCleanup(@()fclose(fid)); %#ok<NASGU>
            fwrite(fid,unicode2native(text,'UTF-8'),'uint8');
        end
    end
end
