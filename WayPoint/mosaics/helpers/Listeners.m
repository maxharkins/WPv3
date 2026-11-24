classdef Listeners
    properties
        lFrameDone
        lVolumeDone
        lStackDone
    end

    methods (Access = public)
        function [obj] = Listeners(hWP)
            if nargin < 1 || isempty(hWP)
                return;
            end
            % Create listeners with anonymous functions that capture 'obj'
            obj.lFrameDone  = addlistener(hWP.hSI.hStackManager, 'nFrameDone',  @(src, evnt)  obj.fFrameDone(src, evnt));
            obj.lVolumeDone = addlistener(hWP.hSI.hStackManager, 'nVolumeDone', @(src, evnt) obj.fVolumeDone(src, evnt));
            %obj.lStackDone  = addlistener(hWP.hSI.hStackManager, 'nStackDone', @(src, evnt) obj.fStackDone(src, evnt));
        end

        function fFrameDone(~, src, ~)
            %disp('frame called')
            hWP = src.hWP;
            if ~hWP.ListenersONCheckBox.Value
                return;
            end
            % A frame event is not an idle acquisition boundary.
            hWP.hSI.abort();
            error('WPStage:LegacyFrameSequencing', ...
                'Frame-driven stage moves are disabled. Use wpRunStageGrabs for confirmed move/grab sequencing.');

        end

        function fVolumeDone(~, ~, ~)
            % XY transitions belong to wpRunStageGrabs, not volume callbacks.
        end

        function fStackDone(~, src, ~)
            disp('STACK DONE')
            hWP = src.hWP;
            if ~hWP.Sequence.CountStacks
                disp('Not counting stacks')
                return;
            end
            disp('counting stacks')
            hWP.Sequence.PathIdx = hWP.Sequence.PathIdx +1;
            if hWP.Sequence.PathIdx > size(hWP.Sequence.StagePath, 1)
                disp('Stacks are all done');
                hWP.Sequence.CountFrames = 0;
                hWP.Sequence.CountVolumes = 0;
                hWP.Sequence.CountStacks = 0;
                return;
            end
            globalDest = hWP.Sequence.StagePath(hWP.Sequence.PathIdx, :);
            if ~strcmpi(hWP.hSI.acqState,'idle')
                error('WPStage:AcquisitionActive','Stack transition requires ScanImage idle.');
            end
            moveId = movementRequest(hWP, 'stage', globalDest);
            wpWaitForStage(hWP,moveId);
            if hWP.Sequence.isAblation
                setAblationStack(hWP, hWP.Sequence.hStacks, hWP.Sequence.PathIdx);
            end
            wpAssertStageAt(hWP,globalDest(1:2));
            hWP.hSI.startGrab();
        end
    end
end
