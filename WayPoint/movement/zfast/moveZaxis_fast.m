function out = moveZaxis_fast(hSI_or_hSICtl, zValue, varargin)
%MOVEZAXIS_FAST Fast Z-only motion API using existing ScanImage handles.
%
% out = moveZaxis_fast(hSI_or_hSICtl, zValue, ...
%     'Type', 'relative|absolute', ...
%     'Frame', 'sample|axes', ...
%     'QueryBefore', false, ...
%     'QueryAfter', false, ...
%     'Blocking', true, ...
%     'PollInterval', 0.005, ...
%     'Timeout', 5)

    p = inputParser;
    p.FunctionName = 'moveZaxis_fast';
    addRequired(p, 'hSI_or_hSICtl');
    addRequired(p, 'zValue', @(x) isnumeric(x) && isscalar(x) && isreal(x) && isfinite(x));
    addParameter(p, 'Type', 'relative', @(s) ischar(s) || isstring(s));
    addParameter(p, 'Frame', 'sample', @(s) ischar(s) || isstring(s));
    addParameter(p, 'QueryBefore', false, @isBoolLike);
    addParameter(p, 'QueryAfter', false, @isBoolLike);
    addParameter(p, 'Blocking', true, @isBoolLike);
    addParameter(p, 'PollInterval', 0.005, @(x) isnumeric(x) && isscalar(x) && isreal(x) && isfinite(x) && x > 0);
    addParameter(p, 'Controller', [], @(x) isempty(x) || isa(x,'WPZController'));
    addParameter(p, 'ServiceFcn', @()[], @(x) isa(x,'function_handle'));
    addParameter(p, 'Timeout', 5, @(x) isnumeric(x) && isscalar(x) && isreal(x) && isfinite(x) && x > 0);
    parse(p, hSI_or_hSICtl, zValue, varargin{:});

    type = lower(validatestring(p.Results.Type, {'relative', 'absolute'}));
    frame = lower(validatestring(p.Results.Frame, {'sample', 'axes'}));
    queryBefore = logical(p.Results.QueryBefore);
    queryAfter = logical(p.Results.QueryAfter);
    blocking = logical(p.Results.Blocking);
    pollInterval = double(p.Results.PollInterval);
    timeout = double(p.Results.Timeout);

    [~, hMotors, hZMotor] = zaxis_fast_resolve(hSI_or_hSICtl);

    service=p.Results.ServiceFcn;
    coordinator=p.Results.Controller;
    if isempty(coordinator)
        coordinator=WPZController(struct('hMotors',hMotors));
    else
        assert(isequal(coordinator.Motors,hMotors) && isequal(coordinator.Motor,hZMotor), ...
            'WPZ:Mapping','moveZaxis_fast controller does not match the ScanImage Z motor.');
    end
    if zaxis_fast_queryMoving(hZMotor)
        error('moveZaxis_fast:MoveInProgress', ...
            'Z move already in progress. Wait for completion before issuing a new move.');
    end

    zBefore = coordinator.read(service);
    assert(strcmp(frame,'sample'),'WPZ:Frame', ...
        'WayPoint Z moves use the ScanImage sample frame. Use ScanImage directly for raw-axis moves.');
    if strcmp(type, 'relative')
        zTarget = zBefore + double(zValue);
    else
        zTarget = double(zValue);
    end

    tMoveStart = tic;
    token=coordinator.begin(zTarget,service);

    coordinator.Timeout_s=timeout;
    if blocking || queryAfter
        zAfter = coordinator.await(token,service);
        deltaActual = zAfter - zBefore;
    else
        zAfter = NaN;
        deltaActual = NaN;
    end
    tMove = toc(tMoveStart);

    out = struct( ...
        'zBefore', zBefore, ...
        'zTarget', zTarget, ...
        'zAfter', zAfter, ...
        'deltaRequested', zTarget - zBefore, ...
        'deltaActual', deltaActual, ...
        'type', type, ...
        'frame', frame, ...
        'blocking', blocking, ...
        'queryBefore', queryBefore, ...
        'queryAfter', queryAfter, ...
        'pollInterval_s', pollInterval, ...
        'timeout_s', timeout, ...
        'tMove_s', tMove,'Token',token,'Controller',coordinator);
end

function tf = isBoolLike(x)
tf = (islogical(x) && isscalar(x)) || ...
    (isnumeric(x) && isscalar(x) && any(x == [0, 1]));
end
