classdef WPPreparedWaveformStore < handle
% Run-local exact waveform cache. Preparation completes before any movement.
    properties (SetAccess=private)
        Folder
        Count=0
        Bytes=0
        Keep=false
    end
    properties (Access=private)
        Entries
    end
    methods
        function obj=WPPreparedWaveformStore(keep,folder)
            if nargin,obj.Keep=logical(keep);end
            root=fileparts(fileparts(mfilename('fullpath')));
            [~,name]=fileparts(tempname);
            obj.Folder=fullfile(root,'build','scan-cache','waveforms',name);
            if nargin>1,obj.Folder=folder;end
            if ~isfolder(obj.Folder),mkdir(obj.Folder);end
            obj.Entries=containers.Map('KeyType','char','ValueType','any');
            files=dir(fullfile(obj.Folder,'*.mat'));files=files(~endsWith({files.name},'.pending.mat'));
            obj.Count=numel(files);obj.Bytes=sum([files.bytes]);
        end
        function [reference,found]=lookup(obj,key)
            found=isKey(obj.Entries,key);reference=[];
            if found,reference=obj.Entries(key);end
            if ~found
                file=fullfile(obj.Folder,[cacheFileKey(key) '.mat']);
                if isfile(file)
                    variables=whos('-file',file,'waveform');
                    assert(~isempty(variables),'WPScan:CacheInvalid','Incomplete cached waveform: %s',file);
                    reference=struct('WaveformFile',file);obj.Entries(key)=reference;found=true;
                end
            end
        end
        function reference=put(obj,key,waveform)
            [reference,found]=obj.lookup(key);if found,return;end
            drive=System.IO.DriveInfo(System.IO.Path.GetPathRoot(obj.Folder));
            details=whos('waveform');
            assert(double(drive.AvailableFreeSpace)>details.bytes+1024^3,'WPScan:DiskFull', ...
                'Waveform cache needs more free disk space. No playback was started.');
            filename=cacheFileKey(key);
            file=fullfile(obj.Folder,[filename '.mat']);
            pending=fullfile(obj.Folder,[filename '.pending.mat']);
            save(pending,'waveform','-v7.3','-nocompression');movefile(pending,file,'f');
            record=dir(file);obj.Bytes=obj.Bytes+record.bytes;obj.Count=obj.Count+1;
            reference=struct('WaveformFile',file);obj.Entries(key)=reference;
        end
        function close(obj)
            if obj.Keep||~isfolder(obj.Folder),return;end
            root=fileparts(fileparts(mfilename('fullpath')));
            base=char(System.IO.Path.GetFullPath(fullfile(root,'build','scan-cache','waveforms')));
            target=char(System.IO.Path.GetFullPath(obj.Folder));
            assert(startsWith(target,[base filesep],'IgnoreCase',true),'WPScan:CachePath','Refusing cache cleanup outside waveform cache.');
            rmdir(target,'s');
        end
    end
end

function name=cacheFileKey(key)
% Geometry plus speed hashes can exceed Windows/MATLAB path limits.
% Keep the complete key in the lookup map; hash long keys for disk names.
    name=key;
    if numel(key)>64,name=wpStrokeKey(double(key));end
end
