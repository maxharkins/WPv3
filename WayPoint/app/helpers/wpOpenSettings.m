function wpOpenSettings(app)
% Session-only settings UI; zoom and Z order are not execution inputs yet.
    if isappdata(app.UIFigure,'WPSettingsPanel')
        panel=getappdata(app.UIFigure,'WPSettingsPanel');
        if isgraphics(panel), figure(panel); return; end
    end
    panel=uifigure('Name','WP Settings','Position',[200 200 530 310], ...
        'Resize','off');
    setappdata(app.UIFigure,'WPSettingsPanel',panel);
    listener=addlistener(app.UIFigure,'ObjectBeingDestroyed',@(~,~)closePanel(panel));
    setappdata(panel,'WPParentListener',listener);
    panel.DeleteFcn=@(~,~)delete(listener);
    g=uigridlayout(panel,[4 2]);
    g.ColumnWidth={170,'1x'}; g.RowHeight={90,45,45,45};
    uilabel(g,'Text','Objective');
    group=uibuttongroup(g,'BorderType','none');
    [~,profiles]=wpObjectiveProfile();
    for k=1:numel(profiles)
        button=uitogglebutton(group,'Text',objectiveLabel(profiles(k).Id), ...
            'Position',[5+(k-1)*130 12 125 60], ...
            'UserData',profiles(k).Id);
        button.Tooltip=profiles(k).Name;
        if strcmp(profiles(k).Id,app.Config.Acquisition.ObjectiveId)
            group.SelectedObject=button;
        end
    end
    group.SelectionChangedFcn=@objectiveChanged;
    uilabel(g,'Text','Imaging zoom (×)');
    imaging=uispinner(g,'Limits',[1 Inf],'Step',0.1, ...
        'Value',app.Config.Acquisition.Imaging.Zoom,'ValueChangedFcn',@imagingChanged);
    imaging.Tooltip='Imaging FOV and mosaic acquisition zoom; execution not connected yet.';
    uilabel(g,'Text','Ablation zoom bounds (×)');
    ablation=uispinner(g,'Limits',[1 Inf],'Step',0.1, ...
        'Value',app.Config.Acquisition.Ablation.Zoom,'ValueChangedFcn',@ablationChanged);
    ablation.Tooltip='Tiling FOV and maximum galvo extent; execution not connected yet.';
    uilabel(g,'Text','Scanning: start Z stack');
    uidropdown(g,'Items',{'Deep','Superficial'}, ...
        'Value',app.Config.Acquisition.Scanning.StartZStack,'ValueChangedFcn',@zChanged);
    function objectiveChanged(~,event)
        app.Config.Acquisition.ObjectiveId=event.NewValue.UserData;
        refreshObjectivePower(app);
    end
    function imagingChanged(source,~)
        app.Config.Acquisition.Imaging.Zoom=source.Value;
    end
    function ablationChanged(source,~)
        app.Config.Acquisition.Ablation.Zoom=source.Value;
    end
    function zChanged(source,~)
        app.Config.Acquisition.Scanning.StartZStack=source.Value;
    end
end

function label=objectiveLabel(id)
    if strcmp(id,'olympus-20x-095w')
        label='20× / 0.95 W';
    elseif strcmp(id,'olympus-10x-030')
        label='10× / 0.30';
    else
        label=id;
    end
end

function closePanel(panel)
    if isgraphics(panel), delete(panel); end
end
