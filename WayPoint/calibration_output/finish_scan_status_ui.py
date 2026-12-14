from pathlib import Path
p=Path('app/helpers/wpDesignAblationPanel.m');s=p.read_text(encoding='utf-8')
for a,b in [("fprintf('[WP ablation] %s | %s\n',caption,message);","fprintf('[WP ablation] %s | %s\\n',caption,message);"),("'Playback did not start\nEnded: %s'","'Playback did not start\\nEnded: %s'"),("'Preparing since %s\nPlayback has not started'","'Preparing since %s\\nPlayback has not started'"),("'Started: %s\nEnded: %s\nElapsed: %s'","'Started: %s\\nEnded: %s\\nElapsed: %s'"),("'Started: %s\nElapsed: %s\nEstimated duration: %s'","'Started: %s\\nElapsed: %s\\nEstimated duration: %s'")]:
 assert a in s,a;s=s.replace(a,b)
s=s.replace("runInfo=wpAblationRunState([],'Preparing');", "runInfo=wpAblationRunState([],'Not started');",1)
s=s.replace("elseif cancelled||app.isCancelled", "elseif cancelled||(isvalid(app)&&app.isCancelled)",1)
s=s.replace("        if ~running&&isgraphics(win)\n            startButton.Text='Start';", "        if ~running&&isgraphics(win)\n            if strcmp(runInfo.State,'Preparing'),setRunState('Failed','Preparation was interrupted before playback started.');updateDetails();end\n            startButton.Text='Start';",1)
s=s.replace("        completed=objectStrokes;\n        total", "        completed=objectStrokes;\n        runInfo.CompletedStrokes=min(runInfo.TotalStrokes,completedBeforeObject+completed);\n        total",1)
needle="runInfo=wpAblationRunState([],'Not started');\nselectionKey"
# Load a prior terminal result when rebuilding just the Design window.
s=s.replace("runInfo=wpAblationRunState([],'Not started');", "runInfo=wpAblationRunState([],'Not started');\nif ~isempty(app)&&isgraphics(app.UIFigure)\n    prior=getappdata(app.UIFigure,'WPDesignLastRun');\n    if isstruct(prior)&&all(isfield(prior,fieldnames(runInfo)))&&any(strcmp(prior.State,{'Completed','Cancelled','Failed'})),runInfo=prior;end\nend",1)
s=s.replace("setappdata(win,'DesignRunInfo',runInfo);\nupdateDetails();\n\n    function h=titleRow", "setRunState(runInfo.State,runInfo.Message);\nupdateDetails();\n\n    function h=titleRow",1)
p.write_bytes(s.encode('utf-8'))
