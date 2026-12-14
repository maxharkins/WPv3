function testAcquisitionSettings()
    root=fileparts(fileparts(mfilename('fullpath')));addpath(genpath(root));
    app=PowerSettingsTestApp();guard=onCleanup(@()delete(app)); %#ok<NASGU>
    cal=struct('A',2,'omega',pi/200,'phi',0,'D',0.01, ...
        'ObjectiveCalibration',wpObjectiveProfile('olympus-20x-095w'),'powerEfficiency',4);
    app.Config.PowerCalibration=wpPowerCalibration(cal);
    refreshObjectivePower(app);assert(strcmp(app.ObjectivePowerValueLabel.Text,'252.5 mW'));
    wpOpenSettings(app);panel=getappdata(app.UIFigure,'WPSettingsPanel');
    panel.Visible='off';
    wpOpenSettings(app);assert(getappdata(app.UIFigure,'WPSettingsPanel')==panel);
    group=findall(panel,'Type','uibuttongroup');
    buttons=findall(group,'Type','uitogglebutton');
    target=buttons(strcmp({buttons.UserData},'olympus-10x-030'));
    group.SelectedObject=target;
    group.SelectionChangedFcn(group,struct('NewValue',target));
    assert(strcmp(app.Config.Acquisition.ObjectiveId,'olympus-10x-030'));
    assert(strcmp(app.ObjectivePowerValueLabel.Text,'—'));
    assert(app.Config.Acquisition.Imaging.Zoom==1.3 && app.Config.Acquisition.Ablation.Zoom==1.3);
    spinners=findall(panel,'Type','uispinner');
    spinner=spinners(1);spinner.Value=2;spinner.ValueChangedFcn(spinner,[]);
    assert(app.Config.Acquisition.Imaging.Zoom==2 || app.Config.Acquisition.Ablation.Zoom==2);
    dropdown=findall(panel,'Type','uidropdown');dropdown.Value='Superficial';
    dropdown.ValueChangedFcn(dropdown,[]);
    assert(strcmp(app.Config.Acquisition.Scanning.StartZStack,'Superficial'));
    delete(panel);wpOpenSettings(app);
    replacement=getappdata(app.UIFigure,'WPSettingsPanel');
    delete(app.UIFigure);
    assert(~isgraphics(replacement));
    disp('PASS: settings selection, independent zooms and objective power invalidation');
end
