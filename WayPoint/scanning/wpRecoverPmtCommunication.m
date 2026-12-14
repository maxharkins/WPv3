function report=wpRecoverPmtCommunication(app)
% Reinitialize configured Scientifica controllers through their normal path.
% Run only after cancelling ablation and stopping ScanImage acquisition.
% Does not command stage movement, acquisition, or PMT power/gain setters.
    if nargin<1,app=[];end
    app=wpResolveStageApp(app);
    assert(strcmpi(app.hSI.acqState,'idle'),'WPChannel:Busy','Stop ScanImage acquisition before PMT recovery.');
    assert(~isequal(getappdata(app.UIFigure,'WPStageScanActive'),true), ...
        'WPChannel:Busy','Cancel the WayPoint scan and wait for it to return before PMT recovery.');
    pmts=app.hSI.hPmts.hPMTs;controllers={};
    for k=1:numel(pmts)
        if iscell(pmts),pmt=pmts{k};else,pmt=pmts(k);end
        if ~isprop(pmt,'hPMTController'),continue;end
        c=pmt.hPMTController;
        if ~isa(c,'dabs.scientifica.PMTController'),continue;end
        metadata=metaclass(c);
        hasReset=any(strcmp({metadata.MethodList.Name},'resetCommunication'));
        if ~isprop(c,'sendingCommand')||~hasReset
            error('WPChannel:PmtDriverReload','The active PMT class lacks the recovery patch. Active source: %s. Do not start ablation.',which(class(c)));
        end
        if ~any(cellfun(@(other)isequal(other,c),controllers)),controllers{end+1}=c;end %#ok<AGROW>
    end
    assert(~isempty(controllers),'WPChannel:PmtMissing','No configured Scientifica PMT controllers were found.');
    for k=1:numel(controllers)
        c=controllers{k};
        if ~isempty(c.TimeoutTimer)&&isvalid(c.TimeoutTimer),stop(c.TimeoutTimer);end
        c.reinit();
        if ~isempty(c.errorMsg),error('WPChannel:PmtRecovery','PMT reinitialization failed: %s',c.errorMsg);end
    end
    clock=tic;
    while any(cellfun(@(c)c.replyPending||~isempty(c.commandQueue),controllers))
        for k=1:numel(controllers)
            if ~isempty(controllers{k}.errorMsg),error('WPChannel:PmtRecovery','PMT communication failed: %s',controllers{k}.errorMsg);end
        end
        if toc(clock)>3,error('WPChannel:PmtRecovery','PMT initialization replies did not finish. Leave ablation stopped.');end
        pause(.02);
    end
    wpAssertPmtCommunication(app.hSI);
    wpSetChannelPaused(app,false);
    report=struct('Controllers',numel(controllers),'Healthy',true,'PendingCommands',0);
    disp(report);
    fprintf('PASS: Scientifica PMT replies recovered; no stage movement or exposure commanded. Verify PMT power/gain in ScanImage before scanning.\n');
end
