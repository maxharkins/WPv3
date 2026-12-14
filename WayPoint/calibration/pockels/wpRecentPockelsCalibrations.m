function [paths, labels] = wpRecentPockelsCalibrations(experimentsRoot)
%WPRECENTPOCKELSCALIBRATIONS Find up to five saved calibrations, newest first.
paths = {};
labels = {};
if isempty(experimentsRoot) || ~isfolder(experimentsRoot)
    return;
end

files = dir(fullfile(experimentsRoot, '*', '*_*', ...
    'calibration', 'pockels_calibration_*.mat'));
files = files(~[files.isdir]);
[~, order] = sort(string({files.name}), 'descend');
for idx = order(:).'
    file = files(idx);
    stamp = regexp(file.name, '^pockels_calibration_(\d{8}_\d{6})\.mat$', 'tokens', 'once');
    [experimentDir, ~] = fileparts(file.folder);
    [yearDir, experimentName] = fileparts(experimentDir);
    [~, year] = fileparts(yearDir);
    experiment = regexp(experimentName, '^\d{4}-\d{2}-\d{2}_(.+)$', 'tokens', 'once');
    if isempty(stamp) || isempty(experiment) || ~strcmp(year, experimentName(1:4))
        continue;
    end
    try
        timestamp = datetime(stamp{1}, 'InputFormat', 'yyyyMMdd_HHmmss', ...
            'Format', 'MMM d, yyyy h:mm:ss a');
    catch
        continue;
    end
    paths{end+1} = fullfile(file.folder, file.name); %#ok<AGROW>
    labels{end+1} = sprintf('%s  |  %s', experiment{1}, char(timestamp)); %#ok<AGROW>
    if numel(paths) == 5
        break;
    end
end
end

