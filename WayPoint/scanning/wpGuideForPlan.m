function guide=wpGuideForPlan(app,plan)
% Resolve the recovery scope belonging to this exact object, in queue order.
    guide=getappdata(app.UIFigure,'WPGuideJob');
    queue=getappdata(app.UIFigure,'WPGuideQueue');
    if isempty(queue),return;end
    assert(isfield(plan,'DesignObject'),'WPScan:JobChanged','Guided queue requires a mesh object.');
    digest=wpStrokeKey([plan.DesignObject.Points(:);double(plan.DesignObject.Faces(:))]);
    matches=find(strcmp({queue.MeshDigest},digest));
    assert(numel(matches)==1,'WPScan:JobChanged','Plan does not match exactly one armed queue object.');
    guide=queue(matches);
end
