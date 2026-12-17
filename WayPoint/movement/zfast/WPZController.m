classdef WPZController < handle
% Async Z coordination; ScanImage owns transforms and the physical adapter.
    properties (SetAccess=private)
        Motors
        Motor
        ActiveToken = []
    end
    properties
        Timeout_s = 11
        MaxAge_s = .1
        Tolerance_um = .1
    end
    methods
        function obj=WPZController(hSI)
            obj.Motors=hSI.hMotors;
            obj.Motor=obj.Motors.hMotorXYZ{3};
            required={'getMoveState','requirePosition','moveWaitForFinish','stopAndWait'};
            assert(all(cellfun(@(name)ismethod(obj.Motor,name),required)), ...
                'WPZ:Adapter','Restart ScanImage with the updated waypointz.Scientifica adapter on the WayPoint path.');
        end
        function z=read(obj,service)
            if nargin<2, service=@()[]; end
            obj.Motor.requirePosition(obj.MaxAge_s,service);
            obj.healthy(); z=obj.sampleZ();
        end
        function value=readCached(obj)
            obj.healthy(); value=obj.sampleZ();
        end
        function token=begin(obj,target,service,queryBefore,assumed)
            if nargin<3, service=@()[]; end
            if nargin<4, queryBefore=true; end
            if nargin<5, assumed=false; end
            validateattributes(target,{'numeric'},{'scalar','real','finite'});
            service(); state=obj.healthy();
            assert(assumed || (~state.Moving && state.PendingID==0),'WPZ:Moving','Z idle check failed at WPZController.begin: moving=%d, pending ID=%d; required moving=0 and pending ID=0 (state check, no timeout).',state.Moving,state.PendingID);
            % A cached transform is usable only after the adapter validates age.
            if queryBefore, obj.read(service); end
            frame=obj.frame();
            if isprop(obj.Motor,'AcquisitionOpenLoop')
                previous=obj.Motor.AcquisitionOpenLoop;
                obj.Motor.AcquisitionOpenLoop=assumed || ~queryBefore;
                resetMode=onCleanup(@()restoreMode(obj.Motor,previous)); %#ok<NASGU>
            end
            try
                if ismethod(obj.Motors,'moveSampleNoQuery')
                    obj.Motors.moveSampleNoQuery([NaN NaN target],true);
                else
                    obj.Motors.moveSample([NaN NaN target],true);
                end
                after=obj.healthy();
                assert(strcmp(state.SessionID,after.SessionID) && after.SubmittedID>state.SubmittedID, ...
                    'WPZ:Dispatch','Z dispatch check failed at WPZController.begin: session changed or submitted ID did not advance (state check, no timeout).');
                token=struct('SessionID',after.SessionID,'MoveID',after.SubmittedID, ...
                    'Target_um',double(target),'Frame',frame);
                obj.ActiveToken=token;
            catch err
                obj.stopAfterError(); rethrow(err);
            end
        end
        function token=stationaryToken(obj,target)
            state=obj.healthy();
            assert(~state.Moving && state.PendingID==0,'WPZ:Moving','Cannot skip a Z move while another command is pending.');
            token=struct('SessionID',state.SessionID,'MoveID',state.SubmittedID, ...
                'Target_um',double(target),'Frame',obj.frame(),'NoMove',true);
            obj.ActiveToken=token;
        end
        function z=await(obj,token,service)
            if nargin<3, service=@()[]; end
            try
                obj.validateToken(token);
                if ~isfield(token,'NoMove') || ~token.NoMove
                    obj.Motor.moveWaitForFinish(obj.Timeout_s,@checkedService);
                end
                state=obj.validateToken(token);
                assert(state.CompletedID==token.MoveID && state.PendingID==0 && ~state.Moving, ...
                    'WPZ:Completion','Z completion check failed at WPZController.await: completed ID=%d, required ID=%d; pending ID=%d (required 0), moving=%d (required 0). State check, no timeout.',state.CompletedID,token.MoveID,state.PendingID,state.Moving);
                z=obj.read(@checkedService);
                obj.validateToken(token);
                assert(abs(z-token.Target_um)<=obj.Tolerance_um,'WPZ:Position', ...
                    'Z position check failed at WPZController.await: actual %g um, target %g um, error %.3f um > tolerance %.3f um (position check, no timeout).',z,token.Target_um,abs(z-token.Target_um),obj.Tolerance_um);
            catch err
                obj.stopAfterError(); rethrow(err);
            end
            function checkedService()
                service(); obj.validateToken(token);
            end
        end
        function assertAt(obj,token)
            state=obj.validateToken(token);
            assert(state.CompletedID==token.MoveID && state.PendingID==0 && ~state.Moving, ...
                'WPZ:Moving','Z completion check failed at WPZController.assertAt: completed ID=%d, required ID=%d; pending ID=%d (required 0), moving=%d (required 0). State check, no timeout.',state.CompletedID,token.MoveID,state.PendingID,state.Moving);
            assert(state.PositionAge_s<=.35,'WPZ:Stale', ...
                ['Z freshness check failed at WPZController.assertAt: position age %.3f s (limit 0.350 s), ' ...
                'pending sample %.3f s, last reply %.3f s, timer running %g, worker alive %g.'], ...
                state.PositionAge_s,diagnostic(state,'PendingSampleAge_s'), ...
                diagnostic(state,'LastReplyAge_s'),diagnostic(state,'TimerRunning'), ...
                diagnostic(state,'WorkerAlive'));
            z=obj.sampleZ();
            assert(abs(z-token.Target_um)<=obj.Tolerance_um,'WPZ:Position','Z position check failed at WPZController.assertAt: error %.3f um > tolerance %.3f um (position check, no timeout).',abs(z-token.Target_um),obj.Tolerance_um);
        end
        function stop(obj)
            state=obj.Motor.getMoveState();
            if state.Moving || state.PendingID~=0 || ~state.StopConfirmed
                obj.Motor.stopAndWait(2,@()drawnow);
            end
            obj.ActiveToken=[];
        end
        function state=healthy(obj)
            state=obj.Motor.getMoveState();
            assert(isempty(state.Fault),'WPZ:Fault','Z adapter-health check failed at WPZController.healthy: %s',state.Fault);
            if isprop(obj.Motors,'errorTf')
                assert(~obj.Motors.errorTf,'WPZ:Fault','Z ScanImage-health check failed at WPZController.healthy: errorTf=true (required false; state check, no timeout).');
            end
        end
    end
    methods (Access=private)
        function state=validateToken(obj,token)
            state=obj.healthy();
            assert(isstruct(token) && strcmp(state.SessionID,token.SessionID) && ...
                state.SubmittedID==token.MoveID && isequaln(obj.frame(),token.Frame), ...
                'WPZ:Token','Z identity check failed at WPZController.validateToken: session, move ID or coordinate frame differs from the scan token (identity check, no timeout).');
            assert(isequaln(obj.ActiveToken,token),'WPZ:Token','Z active-token check failed at WPZController.validateToken: token superseded or stopped (identity check, no timeout).');
        end
        function value=sampleZ(obj)
            if isprop(obj.Motors,'hSI') && isprop(obj.Motors,'hCSSampleRelative')
                % Same coordinate transform as Motors.getPosition, without its
                % fallback query of every legacy motor. The Z adapter already
                % validated/published its latest position before this read.
                point=scanimage.mroi.coordinates.Points(obj.Motors.hSI.hCoordinateSystems.hCSReference,[0 0 0]);
                point=point.transform(obj.Motors.hCSSampleRelative);
                position=point.points;
            else
                position=obj.Motors.samplePosition;
            end
            assert(numel(position)>=3 && isfinite(position(3)),'WPZ:Position','Sample Z is unknown.');
            value=double(position(3));
        end
        function value=frame(obj)
            value=struct('AxisMap',obj.Motors.motorAxisXYZ);
            % Exclude hCSAxesPosition: that transform changes during normal
            % travel. Freeze calibration/alignment/zero transforms instead.
            systems={'hCSSampleRelative','hCSSampleAbsolute','hCSCoordinateSystem', ...
                'hCSMicron','hCSAlignment','hCSRotation','hCSAxesScaling'};
            for k=1:numel(systems)
                name=systems{k};
                if isprop(obj.Motors,name)
                    cs=obj.Motors.(name); value.(name)=cs.toParentAffine;
                end
            end
            if isprop(obj.Motors,'scaleXYZ'), value.Scale=obj.Motors.scaleXYZ; end
            assert(isequal(obj.Motors.hMotorXYZ{3},obj.Motor), ...
                'WPZ:Mapping','ScanImage Z motor mapping changed.');
        end
        function stopAfterError(obj)
            try
                obj.stop();
            catch err
                warning('WPZ:StopUnconfirmed','Z stop could not be confirmed: %s',err.message);
            end
        end
    end
end

function value=diagnostic(state,name)
    value=NaN;
    if isfield(state,name), value=state.(name); end
end

function restoreMode(motor,previous)
    if isvalid(motor), motor.AcquisitionOpenLoop=previous; end
end
