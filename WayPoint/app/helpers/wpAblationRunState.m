function info=wpAblationRunState(info,state,message,at)
% Display/audit state only. Never commands acquisition or hardware.
    if nargin<3,message='';end
    if nargin<4,at=datetime('now','Format','HH:mm:ss');end
    if isempty(info)
        info=struct('State','Not started','Message','','RequestedAt',NaT, ...
            'StartedAt',NaT,'EndedAt',NaT,'CompletedStrokes',0,'TotalStrokes',0);
    end
    state=validatestring(state,{'Not started','Needs slice','Ready','Preparing','Running', ...
        'Pause requested','Paused','Resuming','Cancelling','Completed','Cancelled','Failed'});
    info.State=state;info.Message=message;
    if strcmp(state,'Preparing')&&isnat(info.RequestedAt),info.RequestedAt=at;end
    if strcmp(state,'Running')&&isnat(info.StartedAt),info.StartedAt=at;end
    if any(strcmp(state,{'Completed','Cancelled','Failed'}))&&isnat(info.EndedAt),info.EndedAt=at;end
end
