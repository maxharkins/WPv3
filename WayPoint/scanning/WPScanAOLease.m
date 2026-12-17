classdef WPScanAOLease < handle
% Mutable ownership state survives stack unwinding in onCleanup callbacks.
    properties
        Tasks = {}
        Resources
        Users
        Beam
        Released = false(1,3)
        TaskSignature = []
        WaveformID = 0
        Completed = false
    end
    methods
        function obj=WPScanAOLease(resources,users,beam)
            obj.Resources=resources; obj.Users=users; obj.Beam=beam;
        end
        function release(obj)
            for k=1:numel(obj.Resources)
                r=obj.Resources{k}; user=obj.Users{k};
                if ~r.isUser(user), r.registerUser(user,'Control'); end
                r.unreserve(user); obj.Released(k)=true;
            end
        end
        function resetTasks(obj)
            % Stop the clock producer first, then clear consumers before
            % restoring ownership and applying calibrated beam-off voltage.
            for k=1:numel(obj.Tasks)
                try
                    if obj.Completed
                        obj.Tasks{k}.stop();
                    else
                        % ScanImage's abort suppresses expected warning
                        % 200010 when interrupting finite generation.
                        obj.Tasks{k}.abort();
                    end
                catch
                end
            end
            for k=numel(obj.Tasks):-1:1
                try
                    obj.Tasks{k}.clear();
                catch
                end
            end
            obj.Tasks={};
        end
        function suspend(obj)
            % Release hardware reservations without deleting the retained tasks.
            for k=1:numel(obj.Tasks), obj.Tasks{k}.abort(); end
            for k=numel(obj.Tasks):-1:1, obj.Tasks{k}.control('DAQmx_Val_Task_Unreserve'); end
            for k=1:numel(obj.Resources)
                if obj.Released(k), obj.Resources{k}.reserve(obj.Users{k}); obj.Released(k)=false; end
            end
            obj.Beam.setPowerFraction(0);
        end
        function close(obj)
            obj.resetTasks();
            for k=1:numel(obj.Resources)
                if obj.Released(k)
                    try
                        obj.Resources{k}.reserve(obj.Users{k});
                    catch
                    end
                    obj.Released(k)=false;
                end
            end
            try
                obj.Beam.setPowerFraction(0);
            catch
            end
        end
    end
end
