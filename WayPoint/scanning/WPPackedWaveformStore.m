classdef WPPackedWaveformStore < handle
% Buffered double arrays in one binary file, with a reusable metadata index.
    properties (SetAccess=private)
        Folder
        Count=0
        Bytes=0
        Keep=true
    end
    properties (Access=private)
        Entries
        File=-1
        Lock=[]
        Dirty=false
        LastSpaceCheck=0
    end
    methods
        function self=WPPackedWaveformStore(keep,folder)
            root=fileparts(fileparts(mfilename('fullpath')));
            if nargin<1,keep=false;end
            if nargin<2,[~,name]=fileparts(tempname);folder=fullfile(root,'build','scan-cache','prepared-v2',name);end
            self.Keep=keep;self.Folder=folder;
            if ~isfolder(folder),mkdir(folder);end
            self.Lock=System.IO.FileStream(fullfile(folder,'cache.lock'),System.IO.FileMode.OpenOrCreate, ...
                System.IO.FileAccess.ReadWrite,System.IO.FileShare.None);
            self.Entries=containers.Map('KeyType','char','ValueType','any');
            index=fullfile(folder,'index.mat');
            if isfile(index)
                saved=load(index,'keys','references');
                for k=1:numel(saved.keys)
                    reference=saved.references{k};
                    reference.WaveformFile=fullfile(folder,'samples.bin');
                    self.Entries(saved.keys{k})=reference;
                end
            end
            self.Count=self.Entries.Count;
            self.File=fopen(fullfile(folder,'samples.bin'),'a','ieee-le');
            assert(self.File>=0,'WPScan:CacheWrite','Cannot open packed waveform cache.');
            fseek(self.File,0,'eof');self.Bytes=ftell(self.File);
            references=self.Entries.values;
            for k=1:numel(references)
                r=references{k};
                assert(r.ByteOffset>=0&&r.ByteOffset+8*prod(r.ArraySize)<=self.Bytes, ...
                    'WPScan:CacheInvalid','Packed waveform cache is truncated. No movement or exposure was started.');
            end
            self.LastSpaceCheck=self.Bytes-64*1024^2;
        end
        function [reference,found]=lookup(self,key)
            found=isKey(self.Entries,key);reference=[];
            if found,reference=self.Entries(key);end
        end
        function reference=put(self,key,waveform)
            [reference,found]=self.lookup(key);if found,return;end
            if self.File<0
                self.File=fopen(fullfile(self.Folder,'samples.bin'),'a','ieee-le');
                assert(self.File>=0,'WPScan:CacheWrite','Cannot reopen packed waveform cache.');
                fseek(self.File,0,'eof');
            end
            bytes=8*numel(waveform.Vao);
            if self.Bytes-self.LastSpaceCheck>=64*1024^2
                drive=System.IO.DriveInfo(System.IO.Path.GetPathRoot(self.Folder));
                assert(double(drive.AvailableFreeSpace)>bytes+1024^3,'WPScan:DiskFull', ...
                    'Packed waveform cache needs more free disk space. No exposure was started.');
                self.LastSpaceCheck=self.Bytes;
            end
            offset=ftell(self.File);
            written=fwrite(self.File,waveform.Vao,'double');
            assert(written==numel(waveform.Vao),'WPScan:CacheWrite','Incomplete waveform cache write.');
            metadata=rmfield(waveform,'Vao');
            reference=struct('WaveformFile',fullfile(self.Folder,'samples.bin'), ...
                'ByteOffset',offset,'ArraySize',size(waveform.Vao),'Metadata',metadata);
            self.Entries(key)=reference;self.Count=self.Entries.Count;
            self.Bytes=offset+bytes;self.Dirty=true;
        end
        function finish(self)
            % Flush samples before exposing references to playback/readers.
            if self.File>=0,fclose(self.File);self.File=-1;end
            if ~self.Dirty,return;end
            keys=self.Entries.keys;references=self.Entries.values;
            pending=fullfile(self.Folder,'index.pending.mat');
            save(pending,'keys','references','-v7');
            movefile(pending,fullfile(self.Folder,'index.mat'),'f');self.Dirty=false;
        end
        function close(self)
            if isempty(self.Lock),return;end
            guard=onCleanup(@()self.releaseLock());
            self.finish();clear guard;
            if self.Keep,return;end
            root=fileparts(fileparts(mfilename('fullpath')));
            base=char(System.IO.Path.GetFullPath(fullfile(root,'build','scan-cache','prepared-v2')));
            target=char(System.IO.Path.GetFullPath(self.Folder));
            assert(startsWith(target,[base filesep],'IgnoreCase',true),'WPScan:CachePath','Invalid packed cache cleanup path.');
            rmdir(target,'s');
        end
        function delete(self)
            if self.File>=0,fclose(self.File);self.File=-1;end
            self.releaseLock();
        end
    end
    methods (Access=private)
        function releaseLock(self)
            if ~isempty(self.Lock),self.Lock.Dispose();self.Lock=[];end
        end
    end
end
