classdef WPLineScanCheckpoint < handle
    % Session-local progress. Never dispatches hardware or guesses exposure.
    properties (SetAccess=private)
        Plan
        DoneChunks
        Finished
        Status='running'
        ErrorId=''
        ErrorMessage=''
        InFlight=false
        Tile=0
        Layer=0
        Chunk=1
        RunLog=[]
    end
    methods
        function obj=WPLineScanCheckpoint(plan)
            obj.Plan=plan; obj.DoneChunks=cell(numel(plan.ScanPaths),1); obj.Finished=obj.DoneChunks;
            for t=1:numel(plan.ScanPaths)
                n=numel(plan.ScanPaths{t}); obj.DoneChunks{t}=zeros(n,1); obj.Finished{t}=false(n,1);
                for z=1:n
                    p=plan.ScanPaths{t}{z};
                    if isempty(p)||size(p,1)<2, obj.Finished{t}(z)=true; end
                end
            end
            obj.next();
        end
        function validate(obj,plan)
            if ~isequaln(obj.Plan,plan)
                error('WPScan:ResumePlanChanged', ...
                    'Cannot resume: the stage order, paths, Z selection, mask position, exposure settings or controller session/units changed. Restore the original plan or start a new scan.');
            end
        end
        function tf=canResume(obj)
            tf=any(strcmp(obj.Status,{'recoverable','cancelled'})) && ~obj.InFlight && obj.next();
        end
        function resume(obj,plan)
            obj.validate(plan);
            if ~obj.canResume()
                error('WPScan:ResumeBlocked','Cannot resume this checkpoint: %s',obj.ErrorMessage);
            end
            obj.Status='running'; obj.ErrorId=''; obj.ErrorMessage='';
        end
        function tf=tilePending(obj,t)
            ids=obj.Plan.Work{t}; tf=any(~obj.Finished{t}(ids));
        end
        function select(obj,t,z)
            obj.Tile=t;obj.Layer=z;obj.Chunk=obj.DoneChunks{t}(z)+1;
        end
        function beginChunk(obj,t,z,c,isExposure)
            obj.select(t,z);obj.Chunk=c;obj.InFlight=logical(isExposure);
        end
        function completeChunk(obj,t,z,c)
            obj.DoneChunks{t}(z)=c;obj.InFlight=false;obj.select(t,z);
        end
        function finishLayer(obj,t,z)
            obj.Finished{t}(z)=true;obj.InFlight=false;obj.next();
        end
        function fail(obj,err)
            obj.ErrorId=err.identifier;obj.ErrorMessage=err.message;
            recoverable={'WPStage:PositionChanged','WPStage:NotReady','WPStage:Stale', ...
                'WPStage:Disconnected','WPStage:Unavailable','WPStage:Timeout', ...
                'WPStage:MoveFailed','WPStage:ZReadback', ...
                'WPStage:ZMoveFailed','WPScan:StartupZGuard','WPScan:LayerZGuard'};
            if obj.InFlight
                obj.Status='blocked';
                obj.ErrorMessage=['Exposure completion is uncertain. Automatic replay is blocked. ' err.message];
            elseif any(strcmp(err.identifier,recoverable))
                obj.Status='recoverable';
            else
                obj.Status='blocked';
            end
        end
        function cancel(obj)
            if obj.InFlight
                obj.fail(MException('WPScan:Interrupted','Interrupted during exposure.'));
            else
                obj.Status='cancelled';obj.ErrorMessage='Stopped at a confirmed waveform boundary.';
            end
        end
        function complete(obj)
            obj.Status='completed';obj.InFlight=false;
        end
        function saveLog(obj,log),obj.RunLog=log;end
        function [tf,zWorld]=next(obj)
            tf=false;zWorld=NaN;
            for t=1:numel(obj.Plan.Work)
                for z=obj.Plan.Work{t}(:).'
                    if obj.Finished{t}(z),continue;end
                    obj.select(t,z);tf=true;
                    zWorld=round(obj.Plan.Z{t}(z)/.01)*.01+obj.Plan.MaskPosition(3);return;
                end
            end
        end
        function s=summary(obj)
            s=struct('status',obj.Status,'tile',obj.Tile,'originalLayer',obj.Layer, ...
                'nextChunk',obj.Chunk,'exposureUncertain',obj.InFlight, ...
                'completedChunks',{obj.DoneChunks},'finishedLayers',{obj.Finished}, ...
                'errorId',obj.ErrorId,'errorMessage',obj.ErrorMessage);
        end
    end
end
