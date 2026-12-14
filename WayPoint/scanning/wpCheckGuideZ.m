function policy=wpCheckGuideZ(app,plan,zNow,guide)
% Explicit session override for this commissioned 10x job, without bypassing SI limits.
    policy=[];targets=[plan.Tiles.Z];
    if all(abs(targets-zNow)<800),return;end
    if nargin<4,guide=getappdata(app.UIFigure,'WPGuideJob');end
    policy=guide;
    assert(isstruct(policy)&&isfield(policy,'ArmedDate'),'WPChannel:ZGuard','Large Z range requires the explicitly armed daily job override.');
    profile=wpObjectiveProfile();
    motors=app.hSI.hMotors;
    limit=motors.hPtMaxZLimit;assert(~isempty(limit),'WPChannel:ZGuard','The configured deepest Z limit is missing.');
    absolute=limit.transform(motors.hCSSampleAbsolute);
    wpValidateGuideZ(policy,profile.Id,targets,zNow,motors.hCSSampleRelative.toParentAffine,absolute.points, ...
        char(datetime('today','Format','yyyy-MM-dd')));
end
