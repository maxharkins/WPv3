classdef LineScanMemoryStageClient < MosaicMemoryStageClient
    properties
        Beam
        Stops=0
        Moves=zeros(0,2)
        ChangeSessionOnFresh=false
    end
    methods
        function obj=LineScanMemoryStageClient(beam),obj.Beam=beam;end
        function id=moveAbsolute(obj,xy,varargin)
            assert(obj.Beam.powerFraction==0,'Recovery moved XY with beam enabled');
            obj.Moves(end+1,:)=xy;
            id=moveAbsolute@MosaicMemoryStageClient(obj,xy,varargin{:});
        end
        function id=stop(obj)
            assert(obj.Beam.powerFraction==0,'Recovery stopped XY with beam enabled');
            obj.Stops=obj.Stops+1;stop@MosaicMemoryStageClient(obj);id='stopped';
        end
        function state=waitForFresh(obj,varargin)
            if obj.ChangeSessionOnFresh
                obj.Latest.session='changed-controller';obj.ChangeSessionOnFresh=false;
            end
            state=obj.Latest;
        end
    end
end
