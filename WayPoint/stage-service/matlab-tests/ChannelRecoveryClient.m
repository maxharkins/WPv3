classdef ChannelRecoveryClient < handle
    properties
        Latest=struct('moving',false,'active_id','','reported_xy_um',[0 0])
        Attempts=0
        Stops=0
        Failure='WPStage:Stale'
    end
    methods
        function state=waitForFresh(obj,varargin),state=obj.Latest;end
        function assertReady(~),end
        function id=moveAbsolute(obj,xy,varargin)
            obj.Attempts=obj.Attempts+1;
            if obj.Attempts==1,error(obj.Failure,'Simulated positioning failure');end
            obj.Latest.reported_xy_um=xy;id='recovered-absolute';
        end
        function state=waitForMove(obj,varargin),state=obj.Latest;end
        function stop(obj),obj.Stops=obj.Stops+1;end
    end
end
