function ready=wpMosaicMoveReady(result,state,id,fresh,xy)
% Evaluate value snapshots only. Never read a live client or dispatch callbacks.
    ready=false;
    if ~isequal(fresh,true)||~isstruct(result)||~isscalar(result)|| ...
            ~isfield(result,'phase')||~strcmp(result.phase,'completed')
        return;
    end
    required={'completed_id','active_id','moving','reported_xy_um'};
    if ~isstruct(state)||~isscalar(state)||~all(isfield(state,required)),return;end
    moving=state.moving;
    if ~isequal(moving,false)&&~isequal(moving,0),return;end
    if ~strcmp(state.completed_id,id)||~isempty(state.active_id),return;end
    if isfield(result,'session')&&(~isfield(state,'session')||~strcmp(result.session,state.session)),return;end
    position=state.reported_xy_um;
    if ~isnumeric(position)||numel(position)~=2||any(~isfinite(position(:)))|| ...
            any(abs(position(:)-xy(:))>2),return;end
    ready=true;
end
