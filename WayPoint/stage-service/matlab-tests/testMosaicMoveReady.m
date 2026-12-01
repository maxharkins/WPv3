function testMosaicMoveReady()
% Completion must authorize exactly the settled target from the same session.
    result=struct('phase','completed','session','current');
    state=struct('completed_id','6472','active_id','','moving',false, ...
        'reported_xy_um',[-10926 -29162],'session','current');
    target=[-10926.778615 -29162.176406];
    assert(wpMosaicMoveReady(result,state,'6472',true,target));
    assert(~wpMosaicMoveReady(result,state,'6472',false,target));
    assert(~wpMosaicMoveReady(result,state,'other',true,target));
    bad=state;bad.moving=true;assert(~wpMosaicMoveReady(result,bad,'6472',true,target));
    bad=state;bad.moving=[];assert(~wpMosaicMoveReady(result,bad,'6472',true,target));
    bad=state;bad.active_id='new';assert(~wpMosaicMoveReady(result,bad,'6472',true,target));
    bad=state;bad.session='old';assert(~wpMosaicMoveReady(result,bad,'6472',true,target));
    bad=state;bad.reported_xy_um=target+[5 0];assert(~wpMosaicMoveReady(result,bad,'6472',true,target));
    bad=rmfield(state,'moving');assert(~wpMosaicMoveReady(result,bad,'6472',true,target));
    result.phase='sent';assert(~wpMosaicMoveReady(result,state,'6472',true,target));
    fprintf('PASS: mosaic completion snapshots reject stale, busy, mismatched and malformed telemetry\n');
end
