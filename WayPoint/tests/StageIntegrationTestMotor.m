classdef StageIntegrationTestMotor < handle
    properties
        samplePosition=[0 0 0]
        axesPosition=[0 0 0]
        hMotorXYZ
        motorAxisXYZ=[1 2 3]
        numAxes=1
        ZCommands=[]
        QueryMasks=[]
        SessionID='test-z-session'
        SubmittedID=0
        CompletedID=0
        PendingID=0
        Moving=false
        Fault=''
        PositionAge_s=0
        StopConfirmed=true
        StopCount=0
        AutoComplete=true
        RefreshAllowed=true
        hCSSampleRelative=struct('toParentAffine',eye(4))
    end
    methods
        function obj=StageIntegrationTestMotor(), obj.hMotorXYZ={[],[],obj}; end
        function value=queryMoving(~), value=false; end
        function queryPosition(obj,mask,~), obj.QueryMasks(end+1,:)=mask; end
        function moveSampleZ(obj,target,~)
            obj.moveSampleNoQuery([NaN NaN target],true);
        end
        function moveSampleNoQuery(obj,position,~)
            assert(all(isnan(position(1:2)))); target=position(3);
            obj.ZCommands(end+1)=target;
            obj.SubmittedID=obj.SubmittedID+1; obj.PendingID=obj.SubmittedID;
            obj.Moving=true; obj.StopConfirmed=false;
            obj.samplePosition(3)=target; obj.axesPosition(3)=target;
            if obj.AutoComplete, obj.complete(); end
        end
        function complete(obj)
            obj.CompletedID=obj.PendingID; obj.PendingID=0;
            obj.Moving=false; obj.PositionAge_s=0; obj.StopConfirmed=true;
        end
        function requirePosition(obj,maxAge,service)
            if nargin<2, maxAge=.1; end
            if nargin<3, service=@()[]; end
            service();
            obj.QueryMasks(end+1,:)=[false false true];
            if obj.PositionAge_s>maxAge
                assert(obj.RefreshAllowed,'WayPointZ:UnknownPosition','Position refresh unavailable.');
                obj.PositionAge_s=0;
            end
        end
        function state=getMoveState(obj)
            state=struct('SessionID',obj.SessionID,'SubmittedID',obj.SubmittedID, ...
                'CompletedID',obj.CompletedID,'PendingID',obj.PendingID, ...
                'Moving',obj.Moving,'Fault',obj.Fault,'PositionAge_s',obj.PositionAge_s, ...
                'StopConfirmed',obj.StopConfirmed);
        end
        function moveWaitForFinish(obj,~,service)
            for k=1:10
                service();
                if ~obj.Moving, return; end
            end
            error('WayPointZ:MoveFailed','Timed out.');
        end
        function stopAndWait(obj,~,~)
            obj.StopCount=obj.StopCount+1; obj.PendingID=0;
            obj.Moving=false; obj.StopConfirmed=true;
        end
    end
end
