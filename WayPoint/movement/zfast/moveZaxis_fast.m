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
    addParameter(p, 'AssumePosition', false, @isBoolLike);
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

    [~, hMotors, hZMotor, zAxis] = zaxis_fast_resolve(hSI_or_hSICtl);

    service=p.Results.ServiceFcn;
    coordinator=p.Results.Controller;
    if isempty(coordinator)
        coordinator=WPZController(struct('hMotors',hMotors));
    else
        assert(isequal(coordinator.Motors,hMotors) && isequal(coordinator.Motor,hZMotor), ...
            'WPZ:Mapping','moveZaxis_fast controller does not match the ScanImage Z motor.');
    end
    assumed=logical(p.Results.AssumePosition);
    if ~assumed && zaxis_fast_queryMoving(hZMotor)
        error('moveZaxis_fast:MoveInProgress', ...
            'Z move already in progress. Wait for completion before issuing a new move.');
    end
    
    service();
    zBefore = zaxis_fast_readPosition(hMotors,frame,queryBefore);
    if strcmp(type, 'relative')
        zTarget = zBefore + double(zValue);
    else
        zTarget = double(zValue);
    end

    tMoveStart = tic;
    skipped=~assumed && ~queryBefore && ~queryAfter && abs(zTarget-zBefore)<=1e-9;
    token=[];
    if strcmp(frame,'sample')
        if skipped, token=coordinator.stationaryToken(zTarget);
        else, token=coordinator.begin(zTarget,service,queryBefore,assumed); end
    elseif ~skipped
        count=double(hZMotor.numAxes);
        assert(zAxis<=count,'moveZaxis_fast:InvalidZAxisMapping','Mapped Z axis exceeds motor axis count.');
        target=nan(1,count); target(zAxis)=zTarget;
        hZMotor.moveAsync(target);
    end

    coordinator.Timeout_s=timeout;
    if blocking && ~skipped
        hZMotor.moveWaitForFinish(timeout,service);
    end
    if skipped
        zAfter=zBefore;
        deltaActual=0;
    elseif blocking || queryAfter
        zAfter = zaxis_fast_readPosition(hMotors,frame,queryAfter);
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
