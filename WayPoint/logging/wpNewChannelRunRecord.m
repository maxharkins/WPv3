function result=wpNewChannelRunRecord(plan)
% Typed empty struct arrays permit the first whole-record assignment in MATLAB.
    result=struct('status','prepared','started',datetime('now'),'plan',plan,'progress',[]);
    result.xyMoves=struct('target_um',{},'reported_um',{},'session',{},'moveId',{},'time',{});
    result.zMoves=struct('target_um',{},'reported_um',{},'time',{});
end
