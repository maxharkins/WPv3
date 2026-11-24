function wpResetStageConnection(app)
% Explicit recovery of WP stage clients only. Never deletes ScanImage timers.
    names={'WP stage receive','WP stage connection','WP stage display'};
    for k=1:numel(names)
        timers=timerfindall('Name',names{k});
        for j=1:numel(timers)
            t=timers(j);
            try
                callback=t.TimerFcn;
                if iscell(callback)
                    for n=2:numel(callback)
                        candidate=callback{n};
                        if isa(candidate,'WPStageClient') && isvalid(candidate), delete(candidate); end
                    end
                elseif isa(callback,'function_handle')
                    info=functions(callback);
                    if isfield(info,'workspace')
                        for n=1:numel(info.workspace)
                            values=struct2cell(info.workspace{n});
                            for m=1:numel(values)
                                candidate=values{m};
                                if isa(candidate,'WPStageClient') && isvalid(candidate), delete(candidate); end
                            end
                        end
                    end
                end
            catch ME
                warning('WPStage:Cleanup','Old stage client cleanup: %s',ME.message);
            end
            if isvalid(t), stop(t); delete(t); end
        end
    end
    wpInitializeStageClient(app);
end
