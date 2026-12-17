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
            assert(strcmp(name,'sampClkRate')); value=obj.Rate;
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
        end
        function done=isTaskDone(~), done=true; end
        function stop(obj), obj.event('stop'); end
        function clear(obj), obj.event('clear'); end
        function event(obj,op)
            obj.Notify([obj.Name ':' op]);
            if strcmp(obj.Fail,op), error('Test:DAQ','Injected DAQ failure.'); end
        end
    end
end
