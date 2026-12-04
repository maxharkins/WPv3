classdef WPMosaicSliceQueue < handle
% Hardware event sink: counters only. Never query motors, TCP, UI or user code.
    properties
        Stack
        NumSlices
        Prepared=struct()
        Continuation=[]
        Phase='created'
        Pending={}
    end
    properties (Access=private)
        Servicing=false
    end
    methods
        function obj=WPMosaicSliceQueue(stack,numSlices)
            obj.Stack=stack;obj.NumSlices=numSlices;
        end
        function record(obj,~,~)
            obj.Phase='slice_callback_enter';
            volume=double(obj.Stack.volumesDone)+1;slice=double(obj.Stack.slicesDone);
            if slice==0,volume=volume-1;slice=obj.NumSlices;end
            obj.Pending{end+1}=struct('volume',volume,'slice',slice,'metadata',obj.Prepared);
            obj.Phase='slice_callback_return';
        end
        function value=take(obj)
            value=obj.Pending;obj.Pending={};
        end
        function defer(obj,continuation)
            obj.Phase='continuation_enqueue_enter';obj.Continuation=continuation;
            obj.Phase='continuation_enqueue_return';
        end
        function guard=beginService(obj)
            guard=[];
            if obj.Servicing,return;end
            obj.Servicing=true;
            guard=onCleanup(@()obj.endService());
        end
    end
    methods (Access=private)
        function endService(obj)
            obj.Servicing=false;
        end
    end
end
