classdef StreamPlaybackTestTask < handle
% Deterministic bounded-buffer DAQ model: no hardware or wall-clock timing.
    properties
        Name
        Notify
        Rate=0
        Clock=''
        Count=0
        BufferSize=0
        Data=[]
        Written=0
        Generated=0
        Running=false
        Peer=[]
        Step=1
        Regen=''
        Starts=0
        ChannelCreates=0
        WriteWhileRunning=0
        ReturnZero=false
        ShortWrite=false
        taskName=''
        taskID=[]
        FailClear=false
        Continuous=false
    end
    methods
        function obj=StreamPlaybackTestTask(name,notify), obj.Name=name; obj.Notify=notify; end
        function createAOVoltageChan(obj,~,~), obj.ChannelCreates=obj.ChannelCreates+1; end
        function cfgSampClkTiming(obj,rate,mode,count,clock)
            assert(~obj.Running); obj.Rate=rate; obj.Count=count;
            obj.Continuous=strcmp(mode,'DAQmx_Val_ContSamps');
            if nargin>=5, obj.Clock=clock; end
        end
        function cfgOutputBuffer(obj,n), assert(~obj.Running); obj.BufferSize=n; end
        function set(obj,name,value)
            switch name
                case 'writeRegenMode', obj.Regen=value;
                case 'writeRelativeTo'
                    if strcmp(value,'DAQmx_Val_FirstSample')
                        obj.Data=[]; obj.Written=0; obj.Generated=0;
                    end
                case 'writeOffset', assert(value==0);
                otherwise, error('Test:Property','Unexpected set %s',name);
            end
        end
        function value=get(obj,name)
            switch name
                case 'sampClkRate', value=obj.Rate;
                case 'writeSpaceAvail', value=obj.BufferSize-(obj.Written-obj.Generated);
                case 'writeCurrWritePos', value=obj.Written;
                case 'bufOutputBufSize', value=obj.BufferSize;
                case 'writeTotalSampPerChanGenerated'
                    if obj.Running && isempty(obj.Clock)
                        limit=obj.Count; if obj.Continuous, limit=Inf; end
                        obj.Generated=min([limit,obj.Written,obj.Generated+obj.Step]);
                        if ~isempty(obj.Peer)
                            peerLimit=obj.Peer.Count; if obj.Peer.Continuous, peerLimit=Inf; end
                            obj.Peer.Generated=min(peerLimit,max(0,obj.Generated-1));
                        end
                    end
                    value=obj.Generated;
                otherwise, error('Test:Property','Unexpected get %s',name);
            end
        end
        function count=writeAnalogData(obj,data,timeout,autoStart)
            assert(timeout==0 && ~autoStart);
            count=size(data,1);
            if obj.ShortWrite, count=max(0,count-1); data=data(1:count,:); end
            assert(count<=obj.BufferSize-(obj.Written-obj.Generated),'Test:Overflow','Buffer overflow');
            obj.Data=[obj.Data;data]; obj.Written=obj.Written+count;
            if obj.Running, obj.WriteWhileRunning=obj.WriteWhileRunning+1; end
            obj.Notify([obj.Name ':write']);
            if obj.ReturnZero, count=0; end
        end
        function start(obj)
            assert(obj.Written>=2 && strcmp(obj.Regen,'DAQmx_Val_DoNotAllowRegen'));
            obj.Running=true; obj.Starts=obj.Starts+1; obj.Notify([obj.Name ':start']);
        end
        function done=isTaskDone(obj), done=~obj.Continuous && obj.Generated>=obj.Count; end
        function stop(obj), obj.Running=false; obj.Notify([obj.Name ':stop']); end
        function abort(obj), obj.Running=false; obj.Notify([obj.Name ':abort']); end
        function clear(obj)
            obj.Notify([obj.Name ':clear']);
            if obj.FailClear, error('Test:Underrun','Injected destructor failure.'); end
        end
        function control(obj,op), obj.Notify([obj.Name ':' op]); end
    end
end
