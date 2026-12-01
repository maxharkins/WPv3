classdef MosaicMemoryStageClient < handle
    properties
        Latest=struct('moving',false,'active_id','','reported_xy_um',[0 0], ...
            'completed_id','','software_bounds_um',[-1e5 1e5 -1e5 1e5], ...
            'session','memory-test','sequence',1)
        TelemetryRecoveryCount=0
        Counter=0
        Pending=''
        Target=[0 0]
    end
    methods
        function state=waitForFresh(obj,varargin),state=obj.Latest;end
        function tf=isFresh(~),tf=true;end
        function assertReady(obj),assert(~obj.Latest.moving);end
        function id=moveAbsolute(obj,xy,varargin)
            obj.Counter=obj.Counter+1;id=num2str(obj.Counter);obj.Pending=id;
            obj.Target=xy;obj.Latest.active_id=id;obj.Latest.moving=true;
        end
        function state=waitForMove(obj,varargin),obj.serviceTick();state=obj.Latest;end
        function serviceTick(obj,varargin)
            if isempty(obj.Pending),return;end
            obj.Latest.reported_xy_um=obj.Target;obj.Latest.completed_id=obj.Pending;
            obj.Pending='';obj.Latest.active_id='';obj.Latest.moving=false;
            obj.Latest.sequence=obj.Latest.sequence+1;
        end
        function value=result(obj,id)
            phase='sent';if strcmp(obj.Latest.completed_id,id),phase='completed';end
            value=struct('phase',phase,'detail','');
        end
        function stop(obj),obj.Pending='';obj.Latest.moving=false;obj.Latest.active_id='';end
    end
end
