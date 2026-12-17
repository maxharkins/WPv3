classdef WPScanAOLease < handle
% Mutable ownership state survives stack unwinding in onCleanup callbacks.
    properties
        Tasks = {}
        Resources
        Users
        Beam
        Released = false(1,3)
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
        function close(obj)
            % Stop the clock producer first, then clear consumers before
            % restoring ownership and applying calibrated beam-off voltage.
            for k=1:numel(obj.Tasks)
                try
                    obj.Tasks{k}.stop();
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
