function handleCalibratePockelCellButton(app)
%HANDLECALIBRATEPOCKELLCELLBUTTON Run Pockels calibration from the app button.

if nargin < 1 || isempty(app) || ~isvalid(app)
    error('A valid app handle is required.');
end
fprintf('\n[WP] Starting Pockels calibration workflow...\n');
labFolder = wpFindZhangBrownFolder('StartDir', pwd);
experimentsRoot = '';
if ~isempty(labFolder)
    experimentsRoot = fullfile(labFolder, 'Experiments');
end
offline = isgraphics(app, 'figure');
if offline, parent = app; else, parent = app.UIFigure; end
[userChoice, cal, selectedPath] = chooseCalibration(parent, experimentsRoot, offline);
if offline
    if userChoice == "import", setappdata(parent, 'PockelsCalibration', cal); end
    return;
end
switch userChoice
    case "import"
        fprintf('[WP] Importing selected calibration: %s\n', selectedPath);
    case "recalibrate"
        ctx = wpEnsureDailyExperimentFolder('Create', true);
        cal = pockelsCellPowerCalibration(app.hSI, ...
            'SaveDir', ctx.subdirs.calibration, 'ShowPlot', true);
    otherwise
        fprintf('[WP] Calibration cancelled by user.\n');
        return;
end

if ~isSinSquaredCalibration(cal)
    error(['Loaded calibration is not sin^2-compatible. ' ...
           'Run a fresh calibration with the updated sin^2 model.']);
end

if isprop(app, 'Config') && ~isprop(app, 'Settings')
    app.Config.PockelsCalibration = cal;
    if userChoice == "import"
        app.Config.PockelsCalibrationPath = selectedPath;
    elseif isfield(cal, 'paths') && isfield(cal.paths, 'mat')
        app.Config.PockelsCalibrationPath = cal.paths.mat;
    end
    refreshObjectivePower(app);
    fprintf('[WP] Pockels calibration complete.\n');
    return;
end

app.Settings.PockelsCalibration = cal;
if userChoice == "import"
    app.Settings.PockelsCalibrationPath = selectedPath;
elseif isfield(cal, 'paths') && isfield(cal.paths, 'mat')
    app.Settings.PockelsCalibrationPath = cal.paths.mat;
end

if isprop(app, 'Power_Pct_Edit_Field')
    app.Settings.Power_pct = app.Power_Pct_Edit_Field.Value;
end

if isfield(app.Settings, 'Power_pct') && isnumeric(app.Settings.Power_pct) && isfinite(app.Settings.Power_pct)
    try
        obj_mW = cal.percentToPowerObjective_mW(app.Settings.Power_pct);
        app.Settings.Power_mW = double(obj_mW);
        if isprop(app, 'Power_mW_Edit_Field')
            app.Power_mW_Edit_Field.Value = double(obj_mW);
        end
    catch
    end
end

fprintf('[WP] Pockels calibration complete.\n');
end

function [choice, cal, selectedPath] = chooseCalibration(parent, experimentsRoot, offline)
choice = "cancel";
cal = [];
selectedPath = '';
[recentPaths, recentLabels] = wpRecentPockelsCalibrations(experimentsRoot);
paths = recentPaths;

parentPosition = parent.Position;
dialogSize = [720 308];
dialogPosition = [parentPosition(1:2) + (parentPosition(3:4) - dialogSize)/2, dialogSize];
dialog = uifigure('Name', 'Pockels Calibration', 'WindowStyle', 'modal', ...
    'Position', dialogPosition, 'Resize', 'off', 'Visible', 'off', ...
    'CloseRequestFcn', @(src,~) delete(src));
cleanup = onCleanup(@() closePicker(dialog));

layout = uigridlayout(dialog, [4 2]);
layout.Padding = [14 12 14 12];
layout.RowHeight = {22, 124, 62, '1x'};
layout.ColumnWidth = {320, '1x'};
layout.RowSpacing = 6;
layout.ColumnSpacing = 14;
layout.BackgroundColor = [1 1 1];

recentHeading = uilabel(layout, 'Text', 'Recent calibrations', 'FontWeight', 'bold');
recentHeading.Layout.Row = 1;
recentHeading.Layout.Column = 1;

list = uilistbox(layout, 'Items', recentLabels, 'ItemsData', 1:numel(paths), ...
    'ValueChangedFcn', @updatePreview);
list.Layout.Row = 2;
list.Layout.Column = 1;

preview = uiimage(layout, 'ScaleMethod', 'fit');
preview.Layout.Row = [1 4];
preview.Layout.Column = 2;
previewStatus = uilabel(layout, 'HorizontalAlignment', 'center', 'WordWrap', 'on');
previewStatus.Layout.Row = [1 4];
previewStatus.Layout.Column = 2;

actions = uigridlayout(layout, [2 2]);
actions.Padding = [0 0 0 0];
actions.RowHeight = {28, 28};
actions.RowSpacing = 6;
actions.ColumnSpacing = 8;
actions.BackgroundColor = layout.BackgroundColor;
actions.Layout.Row = 3;
actions.Layout.Column = 1;

uibutton(actions, 'Text', 'Browse files...', 'ButtonPushedFcn', @browseFiles);
loadButton = uibutton(actions, 'Text', 'Load Selected', 'FontWeight', 'bold', ...
    'BackgroundColor', [0.14 0.35 0.75], 'FontColor', [1 1 1], 'ButtonPushedFcn', @loadSelected);
uibutton(actions, 'Text', 'Cancel', 'ButtonPushedFcn', @(~,~) delete(dialog));
recalibrateButton = uibutton(actions, 'Text', 'Recalibrate', 'ButtonPushedFcn', @recalibrate);
if offline, recalibrateButton.Enable = 'off'; end

if isempty(paths)
    list.Items = {'No saved calibrations found'};
    list.Enable = 'off';
else
    list.Value = 1;
end
updatePreview();
dialog.Visible = 'on';
uiwait(dialog);

    function updatePreview(~, ~)
        preview.Visible = 'off';
        previewStatus.Visible = 'on';
        if isempty(paths)
            previewStatus.Text = 'Browse for a calibration or run a new one.';
            loadButton.Enable = 'off';
            return;
        end

        loadButton.Enable = 'on';
        [folder, stem] = fileparts(paths{list.Value});
        plotPath = fullfile(folder, [stem '_plot.png']);
        if isfile(plotPath)
            try
                [plotImage, colorMap] = imread(plotPath);
                if ~isempty(colorMap)
                    plotImage = ind2rgb(plotImage, colorMap);
                elseif ismatrix(plotImage)
                    plotImage = repmat(plotImage, 1, 1, 3);
                end
                preview.ImageSource = plotImage;
                preview.Visible = 'on';
                previewStatus.Visible = 'off';
                return;
            catch
                previewStatus.Text = 'Could not display the saved plot.';
                return;
            end
        end
        previewStatus.Text = 'No saved plot is available for this calibration.';
    end

    function browseFiles(~, ~)
        startDir = experimentsRoot;
        if ~isempty(paths)
            startDir = fileparts(paths{list.Value});
        elseif ~isfolder(startDir)
            startDir = pwd;
        end
        [name, folder] = uigetfile({'*.mat', 'MAT-files (*.mat)'}, ...
            'Select Pockels calibration file', fullfile(startDir, '*.mat'));
        if isequal(name, 0) || ~isvalid(dialog)
            return;
        end

        file = fullfile(folder, name);
        paths = recentPaths;
        labels = recentLabels;
        idx = find(strcmp(paths, file), 1);
        if isempty(idx)
            paths{end+1} = file;
            labels{end+1} = name;
            idx = numel(paths);
        end
        list.Items = labels;
        list.ItemsData = 1:numel(paths);
        list.Enable = 'on';
        list.Value = idx;
        updatePreview();
    end

    function loadSelected(~, ~)
        file = paths{list.Value};
        try
            cal = loadCalibrationFromPath(file);
        catch ME
            uialert(dialog, sprintf('%s\n\n%s', file, ME.message), 'Invalid Calibration File');
            return;
        end
        if ~isfield(cal, 'ObjectiveCalibration')
            warning('WPCal:UnknownObjective', 'This calibration does not record its objective. Verify that it matches the installed lens.');
        else
            current = wpObjectiveProfile();
            if ~strcmp(cal.ObjectiveCalibration.Id, current.Id)
                uialert(dialog, sprintf('This calibration is for %s. The selected objective is %s.', ...
                    cal.ObjectiveCalibration.Name, current.Name), 'Objective mismatch');
                return;
            end
        end
        selectedPath = file;
        choice = "import";
        delete(dialog);
    end

    function recalibrate(~, ~)
        choice = "recalibrate";
        delete(dialog);
    end
end

function closePicker(dialog)
if isvalid(dialog)
    delete(dialog);
end
end

function cal = loadCalibrationFromPath(matPath)
if ~isfile(matPath)
    error('File does not exist.');
end

S = load(matPath, 'PockelsCalibration');
if ~isfield(S, 'PockelsCalibration')
    error('MAT file is missing "PockelsCalibration".');
end

cal = S.PockelsCalibration;
if ~isSinSquaredCalibration(cal)
    error('Calibration model is not sin^2-compatible.');
end
end

function tf = isSinSquaredCalibration(cal)
tf = false;
if ~isstruct(cal) || ~isscalar(cal)
    return;
end

if isfield(cal, 'modelType')
    modelType = lower(strtrim(char(string(cal.modelType))));
    if strcmp(modelType, 'sin2') || strcmp(modelType, 'sin^2')
        tf = true;
        return;
    end
end

if isfield(cal, 'equations') && isstruct(cal.equations) && isfield(cal.equations, 'downstream_W')
    eqDownstream = lower(strtrim(char(string(cal.equations.downstream_W))));
    tf = contains(eqDownstream, 'sin(') && contains(eqDownstream, '^2');
end
end
