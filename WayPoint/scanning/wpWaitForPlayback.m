function wpWaitForPlayback(task,duration_s,service)
% Keep transport leases and stop/error checks alive during a finite NI task.
    started=tic;
    while true
        drawnow; service();
        if task.isTaskDone(), break; end
        if toc(started)>duration_s+5, error('WPScan:DAQTimeout','Finite DAQ playback timed out.'); end
        pause(0.02);
    end
end
