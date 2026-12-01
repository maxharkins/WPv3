classdef NativeMosaicTestDevice < handle
    properties
        volumesDone=0
        active=true
        hScan2D=[]
        hFastZ=struct('outputActive',false)
        hZs=struct('points',zeros(2,3),'subset',@(index)index)
        slicesDone=0
        framesPerSlice=1
        enablePMTZs=[]
        stackActuator='motor'
        timeBetweenSlices_s=[]
        closeShutterBetweenSlices=false
        Deferred=[]
        Events={}
        ZMoves=0
        Triggers=0
    end
    methods
        function defer(obj,callback),obj.Deferred=callback;end
        function record(obj,value),obj.Events{end+1}=value;end
        function setFocusPosition(obj,varargin)
            if wpMosaicContinuation('preserveZ',obj),return;end
            obj.ZMoves=obj.ZMoves+1;obj.record('moveZ');
        end
        function updateStackData(obj,varargin),obj.record('updateAO');end
        function trigIssueSoftwareAcq(obj),obj.Triggers=obj.Triggers+1;obj.record('trigger');end
    end
end
