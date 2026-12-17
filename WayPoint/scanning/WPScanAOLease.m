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
        RawClearFcn = @(id)calllib('nicaiu','DAQmxClearTask',id)
        RemoveTaskRegistryFcn = @wpRemoveClearedTask
        PendingClear = struct('Name',{},'ID',{},'Cleared',{})
        UnresolvedClear = false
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
                task=obj.Tasks{k}; name=''; id=[];
                isDaqTask=isa(task,'dabs.ni.daqmx.Task');
                try, name=task.taskName; id=task.taskID; catch, end
                try
                    task.clear();
                    % MATLAB can report destructor errors as warnings. A
                    % successful ScanImage destructor removes the map entry.
                    if isDaqTask && ischar(name) && ~isempty(name)
                        map=dabs.ni.daqmx.Task.getTaskMap();
                        if isKey(map,name)
                            error('WPScan:DAQCleanup','Task destructor left its registry entry behind.');
                        end
                    end
                catch err
                    if ischar(name) && ~isempty(name) && isnumeric(id) && isscalar(id) && id~=0
                        obj.PendingClear(end+1)=struct('Name',name,'ID',id,'Cleared',false);
                    else
                        obj.UnresolvedClear=true;
                        warning('WPScan:DAQCleanup','Could not clear a DAQ task or recover its handle: %s',err.message);
                    end
                end
            end
            obj.Tasks={};
            pending=obj.PendingClear; obj.PendingClear=struct('Name',{},'ID',{},'Cleared',{});
            for k=1:numel(pending)
                item=pending(k);
                try
                    if ~item.Cleared
                        status=obj.RawClearFcn(item.ID);
                        if ~isscalar(status) || status<0
                            error('WPScan:DAQClear','DAQmxClearTask returned status %s.',mat2str(status));
                        end
                        item.Cleared=true;
                    end
                    obj.RemoveTaskRegistryFcn(item.Name);
                catch err
                    obj.PendingClear(end+1)=item;
                    warning('WPScan:DAQCleanup','Could not clear DAQ task %s: %s',item.Name,err.message);
                end
            end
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
            if obj.UnresolvedClear || ~isempty(obj.PendingClear)
                warning('WPScan:DAQCleanup','DAQ tasks remain reserved; ScanImage ownership could not be restored.');
                try, obj.Beam.setPowerFraction(0);
                catch err, warning('WPScan:DAQCleanup','Could not set beam off: %s',err.message); end
                return;
            end
            for k=1:numel(obj.Resources)
                if obj.Released(k)
                    try
                        obj.Resources{k}.reserve(obj.Users{k});
                    catch err
                        warning('WPScan:DAQCleanup','Could not restore AO resource %d: %s',k,err.message);
                        continue;
                    end
                    obj.Released(k)=false;
                end
            end
            try
                obj.Beam.setPowerFraction(0);
            catch err
                warning('WPScan:DAQCleanup','Could not set beam off: %s',err.message);
            end
        end
    end
end

function wpRemoveClearedTask(name)
    % A failed ScanImage destructor can leave a deleted object in its map.
    map=dabs.ni.daqmx.Task.getTaskMap();
    if isKey(map,name)
        entry=map(name);
        if isvalid(entry)
            error('WPScan:DAQCleanup','Task registry entry %s is still live; refusing to remove it.',name);
        end
        remove(map,name);
    end
end
