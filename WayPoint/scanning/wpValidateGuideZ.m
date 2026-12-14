function wpValidateGuideZ(policy,objective,targets,zNow,frame,limit,today)
% Pure verification of an explicitly scoped daily override.
    assert(isstruct(policy)&&isfield(policy,'ArmedDate')&&strcmp(policy.ArmedDate,today), ...
        'WPChannel:ZGuard','Large Z range requires the explicitly armed daily job override.');
    assert(strcmp(objective,'olympus-10x-030'),'WPChannel:ZGuard','Daily override is restricted to the commissioned 10x/0.30 objective.');
    assert(isequal(frame,policy.SampleFrame),'WPChannel:ZGuard','Sample Z coordinate frame changed since arming.');
    assert(isequal(limit,policy.DeepLimitAbsolute),'WPChannel:ZGuard','Deepest Z limit changed since arming.');
    assert(all(targets>=policy.ZBounds(1)-1e-6&targets<=policy.ZBounds(2)+1e-6),'WPChannel:ZGuard','Plan exceeds the explicitly armed Z envelope.');
    if isfield(policy,'EffectiveDeepLimit_um')
        assert(all(targets<=policy.EffectiveDeepLimit_um),'WPChannel:ZGuard','Requested Z exceeds the additional job-specific deepest bound.');
    end
    assert(all(abs(diff([zNow targets]))<=4000),'WPChannel:ZGuard','A Z transition exceeds the daily 4000 um step override.');
end
