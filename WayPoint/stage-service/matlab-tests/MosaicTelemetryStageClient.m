classdef MosaicTelemetryStageClient < MosaicMemoryStageClient
    properties
        Stale=false
        RecoveryMode='fresh'
        RecoveryCalls=0
        RecoveryTimeout=[]
    end
    methods
        function [fresh,state]=isFresh(obj,varargin)
            fresh=~obj.Stale;state=obj.Latest;
        end
        function state=waitForFresh(obj,varargin)
            if obj.Stale
                obj.RecoveryCalls=obj.RecoveryCalls+1;
                obj.RecoveryTimeout=varargin{1};
                switch obj.RecoveryMode
                    case 'timeout'
                        error('WPStage:Stale','Simulated telemetry recovery timeout');
                    case 'recovery_session'
                        obj.Latest.session='replacement-controller';
                    case 'recovery_position'
                        obj.Latest.reported_xy_um=obj.Latest.reported_xy_um+[10 0];
                end
                obj.Stale=false;
            end
            state=obj.Latest;
        end
    end
end
