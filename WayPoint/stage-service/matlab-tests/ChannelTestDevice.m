classdef ChannelTestDevice < handle
    properties
        wpMosaicContinuationSupported=true
        wpMosaicFixedZSupported=true
        closeShutterBetweenSlices=false
        PowerWriteGuard=[]
        scanZoomFactor=2
        enable=true
        samplePosition=[0 0 10]
        axesPosition=[0 0 14081.5]
        LastAsync=[]
        ReadbackDelayQueries=0
        PendingSamplePosition=[]
        MoveCalls=0
        LastQueryArgs={}
        QueryCalls=0
        framesPerSlice=1
        numSlices=1
        numVolumes=1
        stackMode='slow'
        stackActuator='motor'
        stackDefinition='uniform'
        arbitraryZs=[0;1]
        volumesDone=0
        slicesDone=0
        powers=5
        powerFraction=0
        loggingEnable=false
        channelSave=1
        logFilePath=''
        logFileStem='original'
        logFileCounter=1
        scanPixelTimeMean=2e-6
        hBeams={}
        linesPerFrame=8
        pixelsPerLine=8
    end
    properties (Dependent)
        zs
    end
    methods
        function z=get.zs(obj),z=repelem(obj.arbitraryZs(:),obj.framesPerSlice).';end
        function moveSample(obj,xyz,varargin)
            obj.MoveCalls=obj.MoveCalls+1;
            if ~isempty(varargin),obj.LastAsync=varargin{1};end
            use=isfinite(xyz);
            target=obj.samplePosition;target(use)=xyz(use);
            if obj.ReadbackDelayQueries>0
                obj.PendingSamplePosition=target;
            else
                obj.samplePosition=target;
            end
        end
        function position=queryPosition(obj)
            obj.QueryCalls=obj.QueryCalls+1;
            obj.LastQueryArgs={};
            if ~isempty(obj.PendingSamplePosition)
                if obj.ReadbackDelayQueries>0
                    obj.ReadbackDelayQueries=obj.ReadbackDelayQueries-1;
                else
                    obj.samplePosition=obj.PendingSamplePosition;
                    obj.PendingSamplePosition=[];
                end
            end
            position=obj.samplePosition;
        end
        function setPowerFraction(obj,value)
            if ~isempty(obj.PowerWriteGuard),obj.PowerWriteGuard();end
            obj.powerFraction=value;
        end
    end
end
