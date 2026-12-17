function tWait_s = waitZaxis_fast(hSI_or_hSICtl, varargin)
%WAITZAXIS_FAST Wait until Z motor motion completes.
%
% tWait_s = waitZaxis_fast(hSI_or_hSICtl, 'PollInterval', 0.005, 'Timeout', 5)

    p = inputParser;
    p.FunctionName = 'waitZaxis_fast';
    addRequired(p, 'hSI_or_hSICtl');
    addParameter(p, 'PollInterval', 0.005, @(x) isnumeric(x) && isscalar(x) && isreal(x) && isfinite(x) && x > 0);
    addParameter(p, 'Timeout', 5, @(x) isnumeric(x) && isscalar(x) && isreal(x) && isfinite(x) && x > 0);
    addParameter(p, 'ServiceFcn', @()[], @(x)isa(x,'function_handle'));
    parse(p, hSI_or_hSICtl, varargin{:});

    timeout = double(p.Results.Timeout);
    [~, ~, hZMotor] = zaxis_fast_resolve(hSI_or_hSICtl);

    t0 = tic;
    before=hZMotor.getMoveState();
    hZMotor.moveWaitForFinish(timeout,p.Results.ServiceFcn);
    hZMotor.requirePosition(.1,p.Results.ServiceFcn);
    after=hZMotor.getMoveState();
    assert(strcmp(before.SessionID,after.SessionID) && before.SubmittedID==after.CompletedID && ...
        after.PendingID==0 && ~after.Moving && isempty(after.Fault), ...
        'WPZ:Completion','Z wait did not finish the original move in the original session.');
    tWait_s = toc(t0);
end
