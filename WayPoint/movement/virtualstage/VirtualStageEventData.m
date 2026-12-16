classdef VirtualStageEventData < event.EventData
    properties (SetAccess = private)
        State
        PreviousState
        SessionID
        SequenceNumber
        LocalRevision
        CommandID
        Result
    end
    methods
        function obj = VirtualStageEventData(state, previous, revision, id, result)
            obj.State = state;
            obj.PreviousState = previous;
            obj.SessionID = state.SessionID;
            obj.SequenceNumber = state.SequenceNumber;
            obj.LocalRevision = revision;
            obj.CommandID = id;
            obj.Result = result;
        end
    end
end
