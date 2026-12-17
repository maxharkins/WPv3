function wpOpenSettings(app)
% Session objective, scan planning and Z traversal settings.
    if isappdata(app.UIFigure,'WPSettingsPanel')
        panel=getappdata(app.UIFigure,'WPSettingsPanel');
        if isgraphics(panel), figure(panel); return; end
    end
    if ~isfield(app.Config.Scanning,'BlankBeamInLargeJumps')
        app.Config.Scanning.BlankBeamInLargeJumps=false;
    end
    if ~isfield(app.Config.Scanning,'JumpThreshold_um')
        app.Config.Scanning.JumpThreshold_um=5;
    end
    if ~isfield(app.Config.Scanning,'OpenLoopMotion'), app.Config.Scanning.OpenLoopMotion=false; end
    panel=uifigure('Name','WP Settings','Position',[200 200 560 440], ...
        'Resize','off');
    setappdata(app.UIFigure,'WPSettingsPanel',panel);
    listener=addlistener(app.UIFigure,'ObjectBeingDestroyed',@(~,~)closePanel(panel));
    setappdata(panel,'WPParentListener',listener);
    panel.DeleteFcn=@(~,~)delete(listener);
    g=uigridlayout(panel,[7 2]);
    g.ColumnWidth={190,'1x'}; g.RowHeight={90,45,45,45,35,35,40};
    uilabel(g,'Text','Objective');
    group=uibuttongroup(g,'BorderType','none');
    [~,profiles]=wpObjectiveProfile();
    for k=1:numel(profiles)
        button=uitogglebutton(group,'Text',objectiveLabel(profiles(k).Id), ...
            'Position',[5+(k-1)*130 12 125 60], ...
            'UserData',profiles(k).Id);
        button.Tooltip=profiles(k).Name;
        if strcmp(profiles(k).Id,app.Config.ObjectiveId)
            group.SelectedObject=button;
        end
    end
    group.SelectionChangedFcn=@objectiveChanged;
    uilabel(g,'Text','Imaging zoom (×)');
    imaging=uispinner(g,'Limits',[1 Inf],'Step',0.1, ...
        'Value',app.Config.Imaging.Zoom,'ValueChangedFcn',@imagingChanged);
    imaging.Tooltip='Imaging FOV and mosaic acquisition zoom; execution not connected yet.';
    uilabel(g,'Text','Scanning zoom bounds (×)');
    scanning=uispinner(g,'Limits',[1 Inf],'Step',0.1, ...
        'Value',app.Config.Scanning.Zoom,'ValueChangedFcn',@scanningChanged);
    scanning.Tooltip='Tiling FOV and galvo planning extent; slice again after changing.';
    uilabel(g,'Text','Scanning: start Z stack');
    uidropdown(g,'Items',{'Deep','Superficial'}, ...
        'Value',app.Config.Scanning.StartZStack,'ValueChangedFcn',@zChanged);
    uilabel(g,'Text','Blank beam in large jumps');
    uicheckbox(g,'Text','Enabled','Tag','WPBlankBeamInLargeJumps', ...
        'Value',app.Config.Scanning.BlankBeamInLargeJumps,'ValueChangedFcn',@blankingChanged);
    uilabel(g,'Text','Jump threshold (µm)');
    threshold=uieditfield(g,'numeric','Limits',[0 Inf], ...
        'Value',app.Config.Scanning.JumpThreshold_um, ...
        'Tag','WPJumpThresholdDistance','ValueChangedFcn',@thresholdChanged);
    threshold.Tooltip='Connectors strictly longer than this distance in µm are large jumps.';
    uilabel(g,'Text','Scan/mosaic XY and Z');
    mode=uicheckbox(g,'Text','Open loop (do not wait for arrival)', ...
        'Tag','WPOpenLoopMotion','Value',app.Config.Scanning.OpenLoopMotion, ...
        'ValueChangedFcn',@motionChanged);
    mode.Tooltip='During acquisition, trust commanded XY/Z targets without UI arrival/freshness checks. Exposure may begin during motion. Manual operation stays closed loop.';
    function motionChanged(source,~)
        app.Config.Scanning.OpenLoopMotion=source.Value;
    end
    function objectiveChanged(~,event)
        app.Config.ObjectiveId=event.NewValue.UserData;
        refreshObjectivePower(app);
    end
    function imagingChanged(source,~)
        app.Config.Imaging.Zoom=source.Value;
    end
    function scanningChanged(source,~)
        app.Config.Scanning.Zoom=source.Value;
    end
    function zChanged(source,~)
        app.Config.Scanning.StartZStack=source.Value;
    end
    function blankingChanged(source,~)
        app.Config.Scanning.BlankBeamInLargeJumps=source.Value;
    end
    function thresholdChanged(source,~)
        app.Config.Scanning.JumpThreshold_um=source.Value;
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
