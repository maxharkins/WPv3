classdef MaskedPlaybackTestTask < handle
    properties
        Name
        Notify
        Rate
        Clock = ''
        Count
        BufferSize
        Data = []
        Fail = ''
        ClockEdges = 0
        OnStart = @()[]
        Started = false
    end
    methods
        function obj=MaskedPlaybackTestTask(name,notify)
            obj.Name=name; obj.Notify=notify;
        end
        function createAOVoltageChan(~,~,~), end
        function cfgSampClkTiming(obj,rate,~,count,source)
            obj.Rate=rate; obj.Count=count;
            if nargin>4, obj.Clock=source; end
        end
        function value=get(obj,name)
            switch name
                case 'sampClkRate', value=obj.Rate;
                case 'writeTotalSampPerChanGenerated'
                    if isempty(obj.Clock), value=obj.Count*obj.Started;
                    else, value=min(obj.Count,obj.ClockEdges); end
                otherwise, error('Test:Property','Unexpected property %s',name);
            end
        end
        function set(obj,name,value)
            if strcmp(name,'writeRelativeTo') && strcmp(value,'DAQmx_Val_FirstSample'), obj.Data=[]; end
        end
        function cfgOutputBuffer(obj,n), obj.BufferSize=n; end
        function control(obj,op)
            obj.event(op);
        end
        function writeAnalogData(obj,data,~,autoStart)
            assert(~autoStart);
            obj.Data=[obj.Data;data];
            obj.event('write');
        end
        function start(obj)
            assert(size(obj.Data,1)==obj.Count && obj.BufferSize==obj.Count);
            obj.event('start');
            obj.Started=true; obj.OnStart();
        end
        function done=isTaskDone(obj)
            done=obj.Started && (isempty(obj.Clock) || obj.ClockEdges>=obj.Count+1);
        end
        function stop(obj), obj.event('stop'); end
        function abort(obj), obj.event('abort'); end
        function clear(obj), obj.event('clear'); end
        function event(obj,op)
            obj.Notify([obj.Name ':' op]);
            if strcmp(obj.Fail,op), error('Test:DAQ','Injected DAQ failure.'); end
        end
    end
end
