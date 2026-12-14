function fresh=wpGuideHeartbeatFresh(folder)
% Supervision lapse pauses at a beam-blanked boundary; never interrupts/replays a stroke.
% An explicitly selected periodic-check mode does not gate hardware on chat activity.
    policyFile=fullfile(folder,'periodic-health-checks.json');
    if isfile(policyFile)
        policy=jsondecode(fileread(policyFile));
        if strcmp(policy.Mode,'periodic-health-checks')&&strcmp(policy.JobFolder,folder)&&policy.IntervalMinutes==20
            fresh=true;return;
        end
    end
    file=fullfile(folder,'supervisor-heartbeat.txt');fresh=false;
    if ~isfile(file),return;end
    stamp=System.IO.File.GetLastWriteTimeUtc(file);
    nowUtc=System.DateTime.UtcNow;interval=nowUtc.Subtract(stamp);age=double(interval.TotalSeconds);
    fresh=age>=0&&age<180;
end
