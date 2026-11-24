classdef StageTestSI < handle
    properties
        acqState = 'idle'
        Grabs = 0
        Client
    end
    methods
        function obj=StageTestSI(client), obj.Client=client; end
        function startGrab(obj)
            obj.Client.assertReady();
            assert(isempty(obj.Client.Latest.active_id),'Acquisition started during movement');
            obj.Grabs=obj.Grabs+1;
        end
        function abort(obj), obj.acqState='idle'; end
    end
end
