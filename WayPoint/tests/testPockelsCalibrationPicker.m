function testPockelsCalibrationPicker()
% Exercise main's picker with temporary experiment files and no hardware.
    root=fileparts(fileparts(mfilename('fullpath')));addpath(genpath(root));
    original=pwd;folder=tempname;mkdir(folder);
    lab=fullfile(folder,'Box','Zhang&Brown');mkdir(lab);
    guard=onCleanup(@()cleanup(original,folder)); %#ok<NASGU>
    cd(lab);
    experiments=fullfile(lab,'Experiments');mkdir(experiments);
    parent=uifigure('Visible','off');figureGuard=onCleanup(@()delete(parent)); %#ok<NASGU>
    paths=wpRecentPockelsCalibrations(experiments);assert(isempty(paths));
    clickPicker(parent,false);
    for day=1:7
        out=fullfile(experiments,'2026',sprintf('2026-12-%02d_test',day),'calibration');mkdir(out);
        PockelsCalibration=struct('modelType','sin2','A',1,'omega',pi/200,'phi',0,'D',0,'percentToPowerObjective_mW',@(pct)2*pct); %#ok<NASGU>
        save(fullfile(out,sprintf('pockels_calibration_202612%02d_120000.mat',day)),'PockelsCalibration');
    end
    [paths,labels]=wpRecentPockelsCalibrations(experiments);
    assert(numel(paths)==5 && numel(labels)==5);
    assert(contains(paths{1},'20261207_120000')&&contains(paths{5},'20261203_120000'));
    [out,stem]=fileparts(paths{1});imwrite(uint8(zeros(20,20,3)),fullfile(out,[stem '_plot.png']));
    clickPicker(parent,true);
    cal=getappdata(parent,'PockelsCalibration');assert(cal.percentToPowerObjective_mW(25)==50);
    disp('PASS: recent experiment discovery, empty picker, plot preview and calibration import');
end
function clickPicker(parent,loadSelected)
    setappdata(parent,'PickerTestError','');
    clock=timer('ExecutionMode','fixedSpacing','Period',.2,'StartDelay',1,'TimerFcn',@operate);
    guard=onCleanup(@()delete(clock)); %#ok<NASGU>
    start(clock);handleCalibratePockelCellButton(parent);
    message=getappdata(parent,'PickerTestError');assert(isempty(message),message);
    function operate(~,~)
        dialog=findall(groot,'Type','figure','Name','Pockels Calibration');
        if isempty(dialog)||~strcmp(dialog.Visible,'on'),return;end
        stop(clock);
        try
            assert(isscalar(dialog));
            recalibrate=findall(dialog,'Text','Recalibrate');assert(strcmp(recalibrate.Enable,'off'));
            button=findall(dialog,'Text','Load Selected');
            if loadSelected
                assert(strcmp(button.Enable,'on'));
                previews=findall(dialog,'Type','uiimage');assert(strcmp(previews.Visible,'on'));
                button.ButtonPushedFcn(button,[]);
            else
                assert(strcmp(button.Enable,'off'));delete(dialog);
            end
        catch ME
            setappdata(parent,'PickerTestError',ME.message);
            if ~isempty(dialog)&&isvalid(dialog),delete(dialog);end
        end
    end
end
function cleanup(original,folder)
    cd(original);rmdir(folder,'s');
end
