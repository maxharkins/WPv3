function app=wpResolveStageApp(app)
% Resolve a live WP/ScanImage pair without trusting a stale base variable.
    if nargin<1,app=[];end
    staleSI=liveApp(app)&&~liveSI(app);
    if liveApp(app)&&liveSI(app),return;end
    candidates={};
    figures=findall(groot,'Type','figure');
    for fig=figures(:).'
        candidate=getappdata(fig,'WPApp');
        if ~liveApp(candidate)
            % Existing sessions predate WPApp registration. Their display
            % timer stores the real app in its named callback's second slot.
            display=getappdata(fig,'WPStageDisplayTimer');
            if isempty(display)||~isvalid(display),continue;end
            callback=display.TimerFcn;
            if ~iscell(callback)||numel(callback)<2||~isa(callback{1},'function_handle')|| ...
                    ~strcmp(func2str(callback{1}),'wpStageDisplayTick'),continue;end
            candidate=callback{2};
        end
        if ~liveApp(candidate),continue;end
        if ~liveSI(candidate),staleSI=true;continue;end
        duplicate=cellfun(@(other)isequal(other,candidate),candidates);
        if ~any(duplicate),candidates{end+1}=candidate;end %#ok<AGROW>
    end
    if isempty(candidates)
        if staleSI
            error('WPStage:ScanImageUnavailable','WayPoint has a deleted or missing ScanImage handle. Reopen WayPoint after ScanImage is running.');
        end
        error('WPStage:AppUnavailable','No live WayPoint app was found. Open WayPoint, then run wpReconnectStageTransport without arguments.');
    end
    if numel(candidates)~=1
        error('WPStage:AmbiguousApp','Multiple live WayPoint apps were found. Pass the intended live app handle explicitly.');
    end
    app=candidates{1};
end
function tf=liveApp(app)
    tf=false;
    try
        tf=isscalar(app)&&isobject(app)&&isvalid(app)&&isprop(app,'UIFigure')&& ...
            isprop(app,'hSI')&&isgraphics(app.UIFigure);
    catch
    end
end
function tf=liveSI(app)
    tf=false;
    try
        si=app.hSI;
        tf=isscalar(si)&&isobject(si)&&isvalid(si)&&isprop(si,'acqState');
    catch
    end
end
