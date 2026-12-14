function wpAssertPmtCommunication(si)
% Read configured controller metadata only; never changes PMT power or gain.
    if ~isprop(si,'hPmts')||isempty(si.hPmts),return;end
    pmts=si.hPmts.hPMTs;
    if ~iscell(pmts),pmts=num2cell(pmts);end
    for k=1:numel(pmts)
        pmt=pmts{k};
        if ~isprop(pmt,'hPMTController'),continue;end
        c=pmt.hPMTController;
        if ~isa(c,'dabs.scientifica.PMTController'),continue;end
        reason='';
        if ~isempty(c.errorMsg),reason=c.errorMsg;
        elseif isempty(c.hSerial)||~isvalid(c.hSerial)||~strcmp(c.hSerial.Status,'open')
            reason='serial connection is closed';
        elseif isempty(c.hSerial.BytesAvailableFcn)
            reason='receive callback was disabled';
        elseif numel(c.commandQueue)>32
            reason='status commands are backed up';
        elseif isempty(c.TimeoutTimer)||~isvalid(c.TimeoutTimer)
            reason='reply timeout timer is unavailable';
        elseif c.replyPending&&strcmp(c.TimeoutTimer.Running,'off')&& ...
                ~(isprop(c,'sendingCommand')&&c.sendingCommand)&& ...
                ~(isprop(c,'processingReply')&&c.processingReply)
            reason='a reply is pending but its timeout timer is stopped';
        end
        if ~isempty(reason)
            error('WPChannel:PmtCommunication', ...
                'Scientifica PMT communication is not ready: %s. Reinitialize the PMT controller resource in ScanImage before ablation. No new exposure was started.',reason);
        end
    end
end
