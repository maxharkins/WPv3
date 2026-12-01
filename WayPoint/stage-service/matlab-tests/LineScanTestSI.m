classdef LineScanTestSI < ChannelTestSI
    properties
        hResourceStore
    end
    methods
        function obj=LineScanTestSI()
            obj.hResourceStore=struct('hResources',{{LineScanTestGalvo('x galvo'),LineScanTestGalvo('y galvo')}});
        end
    end
end
