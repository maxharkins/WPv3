classdef StageIntegrationTestMotor < handle
    properties
        samplePosition=[0 0 0]
        axesPosition=[0 0 0]
        hMotorXYZ
        motorAxisXYZ=[1 2 3]
        numAxes=1
        ZCommands=[]
        QueryMasks=[]
    end
    methods
        function obj=StageIntegrationTestMotor(), obj.hMotorXYZ={[],[],obj}; end
        function value=queryMoving(~), value=false; end
        function queryPosition(obj,mask,~), obj.QueryMasks(end+1,:)=mask; end
        function moveSampleZ(obj,target,~)
            obj.ZCommands(end+1)=target;
            obj.samplePosition(3)=target; obj.axesPosition(3)=target;
        end
    end
end
