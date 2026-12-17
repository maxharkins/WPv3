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
        function token=begin(obj,target,service)
            if nargin<3, service=@()[]; end
            validateattributes(target,{'numeric'},{'scalar','real','finite'});
            service(); state=obj.healthy();
            assert(~state.Moving && state.PendingID==0,'WPZ:Moving','Z is already moving.');
            % A cached transform is usable only after the adapter validates age.
            obj.read(service); frame=obj.frame();
            try
                if ismethod(obj.Motors,'moveSampleNoQuery')
                    obj.Motors.moveSampleNoQuery([NaN NaN target],true);
                else
                    obj.Motors.moveSample([NaN NaN target],true);
                end
                after=obj.healthy();
                assert(strcmp(state.SessionID,after.SessionID) && after.SubmittedID>state.SubmittedID, ...
                    'WPZ:Dispatch','ScanImage did not submit a new Z move in the current session.');
                token=struct('SessionID',after.SessionID,'MoveID',after.SubmittedID, ...
                    'Target_um',double(target),'Frame',frame);
                obj.ActiveToken=token;
            catch err
                obj.stopAfterError(); rethrow(err);
            end
        end
        function z=await(obj,token,service)
            if nargin<3, service=@()[]; end
            try
                obj.validateToken(token);
                obj.Motor.moveWaitForFinish(obj.Timeout_s,@checkedService);
                state=obj.validateToken(token);
                assert(state.CompletedID==token.MoveID && state.PendingID==0 && ~state.Moving, ...
                    'WPZ:Completion','Z completion does not match the requested move.');
                z=obj.read(@checkedService);
                obj.validateToken(token);
                assert(abs(z-token.Target_um)<=obj.Tolerance_um,'WPZ:Position', ...
                    'Fresh sample Z %g um differs from target %g um.',z,token.Target_um);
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
                'WPZ:Moving','Z moved or has no matching completion during playback.');
            assert(state.PositionAge_s<=.35,'WPZ:Stale', ...
                ['Z feedback is not fresh enough to start exposure: position age %.3f s (limit 0.350 s), ' ...
                'pending sample %.3f s, last reply %.3f s, timer running %g, worker alive %g.'], ...
                state.PositionAge_s,diagnostic(state,'PendingSampleAge_s'), ...
                diagnostic(state,'LastReplyAge_s'),diagnostic(state,'TimerRunning'), ...
                diagnostic(state,'WorkerAlive'));
            z=obj.sampleZ();
            assert(abs(z-token.Target_um)<=obj.Tolerance_um,'WPZ:Position','Z left the exposure plane.');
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
            assert(isempty(state.Fault),'WPZ:Fault','Z adapter fault: %s',state.Fault);
            if isprop(obj.Motors,'errorTf')
                assert(~obj.Motors.errorTf,'WPZ:Fault','ScanImage reports a motor fault.');
            end
        end
    end
    methods (Access=private)
        function state=validateToken(obj,token)
            state=obj.healthy();
            assert(isstruct(token) && strcmp(state.SessionID,token.SessionID) && ...
                state.SubmittedID==token.MoveID && isequaln(obj.frame(),token.Frame), ...
                'WPZ:Token','Z session, move or coordinate frame changed.');
            assert(isequaln(obj.ActiveToken,token),'WPZ:Token','Z token was superseded or stopped.');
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
