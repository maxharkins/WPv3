classdef StageIntegrationTestTask < handle
    properties
        Checks=0
    end
    methods
        function done=isTaskDone(obj)
            obj.Checks=obj.Checks+1; done=obj.Checks>=3;
        end
    end
end
