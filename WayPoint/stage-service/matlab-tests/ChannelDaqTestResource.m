classdef ChannelDaqTestResource < handle
    properties
        hAOControl
        deviceName='MockDAQ'
        channelID=0
        configured=0
        starts=0
        closed=false
        reserved=true
        power=0
        counts=[]
        FailPositivePower=false
    end
    methods
        function obj=ChannelDaqTestResource(channel)
            obj.hAOControl=obj;
            if nargin,obj.channelID=channel;end
        end
        function tf=isUser(~,~),tf=true;end
        function unreserve(obj,~),obj.reserved=false;end
        function reserve(obj,~),obj.reserved=true;end
        function createAOVoltageChan(obj,~,~),obj.configured=obj.configured+1;end
        function cfgOutputBuffer(~,~),end
        function cfgSampClkTiming(obj,~,~,count),obj.counts(end+1)=count;end
        function writeAnalogData(obj,data,~,~),assert(size(data,1)==obj.counts(end));end
        function start(obj),obj.starts=obj.starts+1;end
        function waitUntilTaskDone(~),end
        function stop(~),end
        function control(~,~),end
        function clear(obj),obj.closed=true;end
        function setPowerFraction(obj,value)
            if value>0&&obj.FailPositivePower,error('Test:BeamEnable','Injected beam enable failure');end
            obj.power=value;
        end
    end
end
