function measurements=wpDaqSetupProfileLines(functionTable)
% Report source-line wall times inside the installed DAQmx wrapper.
    persistent sourceLines
    if isempty(sourceLines),sourceLines=containers.Map('KeyType','char','ValueType','any');end
    probes={
        'Task.m',    "apiCall('DAQmxCreateTask'",            'daq_driver_create_task';
        'Task.m',    "apiCall('DAQmxGetTaskName'",           'daq_driver_read_task_name';
        'Task.m',    "apiCall('DAQmxGetDevAOVoltageRngs'",   'daq_driver_query_ao_ranges';
        'Channel.m', '.apiCall(createFunc,task.taskID',      'daq_driver_create_voltage_channels';
        'Channel.m', "getQuiet(obj(count).task,'taskChannels')", 'daq_driver_read_channel_names';
        'Channel.m', 'obj(count).device = dabs.ni.daqmx.Device',  'daq_bind_channel_device';
        'AOChan.m',  ".getQuiet('resolution')",             'daq_driver_read_channel_resolution'};
    measurements=struct('operation',{},'seconds',{},'calls',{});
    for i=1:size(probes,1)
        suffix=[filesep probes{i,1}];
        elapsed=0;calls=0;
        for entry=reshape(functionTable,1,[])
            path=replace(entry.FileName,'/',filesep);
            if ~endsWith(path,suffix)||~contains(path,[filesep '+daqmx' filesep])||isempty(entry.ExecutedLines)
                continue;
            end
            if ~isKey(sourceLines,path),sourceLines(path)=splitlines(string(fileread(path)));end
            lines=find(contains(sourceLines(path),probes{i,2}));
            rows=entry.ExecutedLines(ismember(entry.ExecutedLines(:,1),lines),:);
            calls=calls+sum(rows(:,2));elapsed=elapsed+sum(rows(:,3));
        end
        if calls>0
            measurements(end+1)=struct('operation',probes{i,3},'seconds',elapsed,'calls',calls); %#ok<AGROW>
        end
    end
end
