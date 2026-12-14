from pathlib import Path
p=Path('app/helpers/wpDesignAblationPanel.m');s=p.read_text(encoding='utf-8')
s=s.replace('started = NaT;',"started = NaT;\nrunInfo=wpAblationRunState([],'Not started');",1)
s=s.replace("run.RowHeight={20,27,7,'1x',17};", "run.RowHeight={32,29,8,'1x',32};",1)
s=s.replace("titleRow(run,1,'Ablation');", "runStatus=uilabel(run,'Text','NOT STARTED','Tag','DesignRunState', ...\n    'FontWeight','bold','FontSize',15,'FontColor',fg,'WordWrap','on');\nrunStatus.Layout.Row=1;runStatus.Layout.Column=1;",1)
s=s.replace("'Limits',[0 1],'MajorTicks',[],'MinorTicks',[]", "'Limits',[0 1],'MajorTicks',[],'MinorTicks',[],'Tag','DesignRunProgressBar'",1)
s=s.replace("timeLabel = uilabel(details,'FontColor',fg,'FontSize',11,'WordWrap','on');", "timeLabel = uilabel(details,'FontColor',fg,'FontSize',11,'WordWrap','on','Tag','DesignRunTimes');",1)
s=s.replace("counts = uilabel(run,'FontColor',fg,'FontSize',11);", "counts = uilabel(run,'FontColor',fg,'FontSize',11,'WordWrap','on','Tag','DesignRunCounts');",1)
s=s.replace("updateDetails();\n\n    function h=titleRow", "setappdata(win,'DesignRunInfo',runInfo);\nupdateDetails();\n\n    function h=titleRow",1)
s=s.replace("startButton.Enable='off';progress.Value=0;\n        set(box", "startButton.Enable='off';\n        if ~any(strcmp(runInfo.State,{'Completed','Cancelled','Failed'}))\n            setRunState('Needs slice','Slice the current settings before starting.');progress.Value=0;\n        end\n        set(box",1)
s=s.replace("            startButton.Enable='on';\n            updateDetails();\n        catch ME", "            startButton.Enable='on';\n            runInfo=wpAblationRunState([],'Ready');setRunState('Ready','Click Start to begin preparation.');\n            updateDetails();\n        catch ME",1)
s=s.replace("            if paused,startButton.Text='Resume';else,startButton.Text='Pause';end", "            if paused\n                startButton.Text='Resume';\n                if connected,setRunState('Pause requested','Waiting for a blanked boundary.');else,setRunState('Paused','Simulation paused.');end\n            else\n                startButton.Text='Pause';\n                if connected,setRunState('Resuming','Waiting for boundary checks.');else,setRunState('Running','Simulation running.');end\n            end\n            updateDetails();",1)
s=s.replace("                uialert(win,ME.message,'Ablation');return;", "                runInfo=wpAblationRunState([],'Failed',ME.message);setRunState('Failed',ME.message);updateDetails();\n                uialert(win,ME.message,'Ablation');return;",1)
s=s.replace("starting=true;startButton.Text='Preparing...';", "runInfo=wpAblationRunState([],'Preparing');\n        runInfo.TotalStrokes=sum(cellfun(@(part)part.Strokes,queue));\n        setRunState('Preparing','Saving parameters and building waveforms; playback has not started.');\n        starting=true;startButton.Text='Preparing...';",1)
s=s.replace("                uialert(win,sprintf('Scan parameters could not be saved.", "                setRunState('Failed',ME.message);updateDetails();\n                uialert(win,sprintf('Scan parameters could not be saved.",1)
s=s.replace("        started=datetime('now','Format','h:mm a');", "        started=NaT;",1)
s=s.replace("        if ~connected\n            simulator=timer", "        if ~connected\n            setRunState('Running','Simulation running; no hardware exposure.');\n            simulator=timer",1)
s=s.replace("            if strcmp(ME.identifier,'WPChannel:Cancelled')\n                design.setRunStatus(objectIndex,'Cancelled');", "            if strcmp(ME.identifier,'WPChannel:Cancelled')\n                design.setRunStatus(objectIndex,'Cancelled');setRunState('Cancelled',ME.message);",1)
s=s.replace("                design.setRunStatus(objectIndex,'Failed');\n                if isgraphics", "                design.setRunStatus(objectIndex,'Failed');setRunState('Failed',ME.message);\n                if isgraphics",1)
s=s.replace("    function finishConnectedRun()\n", "    function finishConnectedRun()\n        if ~any(strcmp(runInfo.State,{'Completed','Cancelled','Failed'}))\n            if all(strcmp(design.RunStatus,'Completed'))\n                setRunState('Completed','All objects finished; exposure playback has ended.');\n            elseif cancelled||app.isCancelled\n                setRunState('Cancelled','Stopped before the queue completed.');\n            else\n                setRunState('Failed','Interrupted before the queue completed.');\n            end\n        end\n",1)
s=s.replace("                finish();return;", "                setRunState('Completed','All simulated objects finished.');finish();return;",1)
s=s.replace("    function updateProgress(objectStrokes)\n", "    function updateProgress(objectStrokes)\n        completed=objectStrokes;\n",1)
s=s.replace("        if strcmp(record.status,'Playback ready')\n            preparing=false;startButton.Text='Pause';startButton.Enable='on';\n        end", "        if strcmp(record.status,'Playback ready')\n            preparing=false;startButton.Text='Pause';startButton.Enable='on';\n            setRunState('Running','Scan workflow started: positioning and exposure playback.');\n        elseif any(strcmp(record.status,{'Paused','Resuming','Running'}))\n            setRunState(record.status,'');\n        elseif strcmp(record.status,'Preparing waveforms')\n            setRunState('Preparing','Building waveforms; next playback has not started.');\n        end",1)
s=s.replace("        tile=currentTile;frame=currentFrame;\n        showWaveform", "        tile=currentTile;frame=currentFrame;\n        if strcmp(runInfo.State,'Resuming'),setRunState('Running','Positioning and exposure playback.');end\n        showWaveform",1)
a=s.index('    function updateDetails()');b=s.index('    function tf = isCancelled()',a)
s=s[:a]+'''    function setRunState(state,message)
        previous=runInfo.State;
        runInfo=wpAblationRunState(runInfo,state,message);
        if strcmp(state,'Running'),started=runInfo.StartedAt;end
        if ~isempty(design.hScanPlan)&&running
            runInfo.CompletedStrokes=min(runInfo.TotalStrokes,completedBeforeObject+completed);
        end
        caption=upper(state);
        if ~connected&&any(strcmp(state,{'Running','Paused','Completed','Cancelled','Failed'})),caption=['SIMULATION: ' caption];end
        runStatus.Text=caption;runStatus.Tooltip=message;
        switch state
            case 'Completed',runStatus.FontColor=[.35 1 .45];
            case {'Failed','Cancelled'},runStatus.FontColor=[1 .45 .35];
            case {'Preparing','Pause requested','Paused','Resuming','Cancelling'},runStatus.FontColor=[1 .8 .3];
            case 'Running',runStatus.FontColor=[.25 .85 1];
            otherwise,runStatus.FontColor=fg;
        end
        setappdata(win,'DesignRunInfo',runInfo);
        if any(strcmp(state,{'Completed','Cancelled','Failed'}))
            setappdata(win,'DesignLastRun',runInfo);
            if ~isempty(app)&&isgraphics(app.UIFigure),setappdata(app.UIFigure,'WPDesignLastRun',runInfo);end
        end
        if ~strcmp(previous,state)
            fprintf('[WP ablation] %s | %s\n',caption,message);
        end
        drawnow limitrate nocallbacks;
    end

    function updateDetails()
        terminal=any(strcmp(runInfo.State,{'Completed','Cancelled','Failed'}));
        if isempty(plan)&&~terminal
            timeLabel.Text='';counts.Text='';return;
        end
        if terminal
            counts.Text=sprintf('%s | %d/%d strokes finished',runInfo.State,runInfo.CompletedStrokes,runInfo.TotalStrokes);
        elseif ~isempty(plan)
            counts.Text=sprintf('Object %d/%d | Tile %d/%d | Z %d/%d | %.0f%%', ...
                objectIndex,numel(design.hScanPlan.Objects),tile,numel(plan.Tiles), ...
                frame,numel(plan.Tiles(tile).Z),100*progress.Value);
        end
        if isnat(runInfo.StartedAt)
            if terminal
                timeLabel.Text=sprintf('Playback did not start\nEnded: %s',timeText(runInfo.EndedAt));
            elseif strcmp(runInfo.State,'Preparing')
                timeLabel.Text=sprintf('Preparing since %s\nPlayback has not started',timeText(runInfo.RequestedAt));
            else
                timeLabel.Text=['Estimated duration: ' durationText(estimate)];
            end
        elseif terminal
            timeLabel.Text=sprintf('Started: %s\nEnded: %s\nElapsed: %s', ...
                timeText(runInfo.StartedAt),timeText(runInfo.EndedAt),durationText(seconds(runInfo.EndedAt-runInfo.StartedAt)));
        else
            timeLabel.Text=sprintf('Started: %s\nElapsed: %s\nEstimated duration: %s', ...
                timeText(runInfo.StartedAt),durationText(seconds(datetime('now')-runInfo.StartedAt)),durationText(estimate));
        end
        setappdata(win,'DesignRunInfo',runInfo);
    end

    function value=timeText(time)
        if isnat(time),value='--';else,time.Format='HH:mm:ss';value=char(time);end
    end

'''+s[b:]
s=s.replace("        cancelled=true;\n        if running && ~connected", "        cancelled=true;\n        if running,setRunState('Cancelling','Waiting for a safe boundary.');updateDetails();end\n        if running && ~connected",1)
s=s.replace("            design.setRunStatus(objectIndex,'Cancelled');\n            finish();", "            design.setRunStatus(objectIndex,'Cancelled');setRunState('Cancelled','Simulation cancelled.');\n            finish();",1)
s=s.replace("        if ~design.PlanIsCurrent, invalidatePreview(); else, startButton.Enable='on';updateDetails(); end\n    end\n\n    function dispose", "        if strcmp(runInfo.State,'Completed'),progress.Value=1;end\n        if ~design.PlanIsCurrent, invalidatePreview(); else, startButton.Enable='on';updateDetails(); end\n        if strcmp(runInfo.State,'Completed')\n            title='Scan completed';if ~connected,title='Simulation completed';end\n            uialert(win,sprintf('%s\\nStarted: %s\\nEnded: %s',runInfo.Message,timeText(runInfo.StartedAt),timeText(runInfo.EndedAt)), ...\n                title,'Icon','success','Modal',false);\n            beep;\n        end\n    end\n\n    function dispose",1)
p.write_bytes(s.encode('utf-8'))
