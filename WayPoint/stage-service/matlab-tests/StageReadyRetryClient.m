classdef StageReadyRetryClient < handle
    properties
        Latest=struct('reported_xy_um',[10 20])
        Attempts=0
        Stops=0
        Failure='WPStage:Stale'
    end
    methods
        function state=waitForFresh(obj,varargin),state=obj.Latest;end
        function assertReady(obj)
            obj.Attempts=obj.Attempts+1;
            if obj.Attempts==1,error(obj.Failure,'Simulated readiness failure');end
        end
        function stop(obj),obj.Stops=obj.Stops+1;end
    end
end
