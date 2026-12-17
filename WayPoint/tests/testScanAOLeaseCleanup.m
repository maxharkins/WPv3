function testScanAOLeaseCleanup()
% An underrun must not prevent the underlying DAQ task from being cleared.
    root=fileparts(fileparts(mfilename('fullpath')));
    addpath(fullfile(root,'scanning'),fullfile(root,'tests'));
    events={}; rawFails=false;
    r=struct('reserve',@(~)note('reserve'));
    beam=struct('setPowerFraction',@(~)note('beam off'));
    lease=WPScanAOLease({r,r,r},{[],[],[]},beam);
    a=StreamPlaybackTestTask('beam',@note); a.taskName='WP_StreamBeam'; a.taskID=uint64(123); a.FailClear=true;
    b=StreamPlaybackTestTask('xy',@note); b.taskName='WP_StreamXY'; b.taskID=uint64(456); b.FailClear=true;
    lease.Tasks={a,b}; lease.Released(:)=true;
    lease.RawClearFcn=@rawClear; lease.RemoveTaskRegistryFcn=@removeEntry;
    lease.close();
    assert(isequal(events,{'beam:abort','xy:abort','xy:clear','beam:clear', ...
        'raw:456','remove:WP_StreamXY','raw:123','remove:WP_StreamBeam', ...
        'reserve','reserve','reserve','beam off'}));
    assert(isempty(lease.PendingClear) && ~any(lease.Released));
    % A failed driver clear retains the handle and blocks ownership restore;
    % a later close retries it instead of losing the only handle.
    events={}; rawFails=true;
    lease=WPScanAOLease({r,r,r},{[],[],[]},beam);
    a=StreamPlaybackTestTask('beam',@note); a.taskName='WP_StreamBeam'; a.taskID=uint64(123); a.FailClear=true;
    lease.Tasks={a}; lease.Released(:)=true;
    lease.RawClearFcn=@rawClear; lease.RemoveTaskRegistryFcn=@removeEntry;
    lease.close();
    assert(numel(lease.PendingClear)==1 && all(lease.Released) && ~any(strcmp(events,'reserve')));
    rawFails=false; lease.close();
    assert(isempty(lease.PendingClear) && ~any(lease.Released));
    fprintf('PASS: DAQ cleanup after destructor failure and retry\n');
    function status=rawClear(id)
        note(sprintf('raw:%d',id));
        if rawFails, status=-1; else, status=0; end
    end
    function removeEntry(name), note(['remove:' name]); end
    function note(event), events{end+1}=event; end
end
