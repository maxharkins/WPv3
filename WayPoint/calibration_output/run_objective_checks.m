cd(fileparts(fileparts(mfilename('fullpath'))));
addpath(genpath(pwd));
fprintf('Preference directory: %s\n',prefdir);
files={'calibration/wpObjectiveProfile.m','calibration/wpAblationFOV.m', ...
 'calibration/wpValidateAblationPaths.m','app/helpers/wpDesignAblationPanel.m', ...
 'planning/prepSequence.m','planning/wpBuildMeshScanPaths.m','models/Stacks.m', ...
 'scanning/startScanMapping.m','stage-service/matlab-tests/testObjectiveCalibration.m', ...
 'stage-service/matlab-tests/testObjectiveSettings.m'};
for k=1:numel(files)
 issues=checkcode(files{k},'-id');
 syntax=issues(strcmp({issues.id},'PARSE'));
 assert(isempty(syntax),'Syntax error in %s',files{k});
end
fprintf('PASS: changed MATLAB files parse\n');
testObjectiveCalibration;
testObjectiveSettings;
testMeshTileClipping;
testAdaptiveStageCoverage;
testMeshStageIntervals;

