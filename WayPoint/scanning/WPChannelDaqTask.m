classdef WPChannelDaqTask < handle
    % Own the fixed galvo outputs for one ablation run.
    properties (SetAccess=private)
        Task=[]
        Device
        Channels
        SetupTiming=struct()
    end
    properties (Access=private)
        AO
        Users
        Released
    end
    methods
        function obj=WPChannelDaqTask(hx,hy,waveform,createTask)
            if nargin<4,createTask=@()dabs.ni.daqmx.Task();end
            obj.Users={hx,hy};
            obj.AO=cellfun(@(user)user.hAOControl,obj.Users,'UniformOutput',false);
            obj.Released=false(size(obj.AO));
            obj.Device=waveform.device;
            obj.Channels=waveform.channels;
            devices=cellfun(@(ao)strcmp(ao.deviceName,obj.Device),obj.AO);
            channels=cellfun(@(ao)ao.channelID,obj.AO);
            assert(all(devices)&&isequal(channels,obj.Channels),'Prepared waveform does not match the live DAQ channels.');
            try
                started=tic;
                for i=1:numel(obj.AO)
                    if ~obj.AO{i}.isUser(obj.Users{i}),obj.AO{i}.registerUser(obj.Users{i},'Control');end
                end
                obj.SetupTiming.galvo_register_ao_users=toc(started);
                started=tic;
                for i=1:numel(obj.AO)
                    obj.AO{i}.unreserve(obj.Users{i});
                    obj.Released(i)=true;
                end
                obj.SetupTiming.galvo_release_scanimage_ao=toc(started);
                started=tic;
                obj.Task=createTask();
                obj.SetupTiming.galvo_create_daq_task=toc(started);
                started=tic;
                obj.Task.createAOVoltageChan(obj.Device,obj.Channels);
                obj.SetupTiming.galvo_configure_voltage_channels=toc(started);
            catch ME
                obj.close();
                rethrow(ME);
            end
        end
        function close(obj)
            if ~isempty(obj.Task)
                task=obj.Task;obj.Task=[];
                try task.stop();catch,end
                try task.clear();catch ME,warning('WPChannel:DAQCleanup','%s',ME.message);end
            end
            for i=find(obj.Released)
                try
                    obj.AO{i}.reserve(obj.Users{i});
                    obj.Released(i)=false;
                catch ME
                    warning('WPChannel:DAQCleanup','%s',ME.message);
                end
            end
        end
        function delete(obj),obj.close();end
    end
end
