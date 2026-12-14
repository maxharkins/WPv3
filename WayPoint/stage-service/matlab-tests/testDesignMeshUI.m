function testDesignMeshUI()
% Real placement controls, Apply/Cancel and the shared STL import dialogs.
    v=[0 0 0;40 0 0;40 30 0;0 30 0;0 0 10;40 0 10;40 30 10;0 30 10];
    f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
    win=wpOpenDesignWorkspace([]);guard=onCleanup(@()cleanup()); %#ok<NASGU>
    scene=getappdata(win,'Scene');scene.addMesh(v,f,'Placement box');select=getappdata(win,'Select');select(1);
    anchor=findobj(win,'Tag','DesignMeshAnchorChoice');depth=findobj(win,'Tag','DesignObjectZA');
    before=scene.Objects{1}.Points;anchor.Value='max';anchor.ValueChangedFcn(anchor,[]);
    assert(isequal(scene.Objects{1}.Points,before),'Changing anchor moved the mesh');assert(depth.Value==10);
    depth.Value=250;depth.ValueChangedFcn(depth,[]);points=scene.Objects{1}.Points;
    assert(min(points(:,3))==240&&max(points(:,3))==250);
    anchor.Value='min';anchor.ValueChangedFcn(anchor,[]);assert(depth.Value==240);
    mode=findobj(win,'Tag','DesignMeshMode');mode.Value=1;mode.ValueChangedFcn(mode,[]);assert(scene.Objects{1}.FillEnabled);
    saved=scene.snapshot();scene.restore(saved);assert(scene.Objects{1}.FillEnabled);
    phase=1;failure=[];timerHandle=timer('ExecutionMode','fixedSpacing','Period',.2,'TimerFcn',@operate);
    timerGuard=onCleanup(@()stopTimer(timerHandle)); %#ok<NASGU>
    start(timerHandle);
    [out,fill,accepted]=wpDesignMeshDialog(v,f,'Placement test',[20 15],0,true);
    stop(timerHandle);if ~isempty(failure),rethrow(failure);end
    assert(accepted&&fill);assert(abs(max(out(:,3))+30)<1e-9&&abs(min(out(:,3))+50)<1e-9);
    assert(max(abs((min(out,[],1)+max(out,[],1))/2-[100 -200 -40]))<1e-9);
    % Cancel returns original geometry and mode, even after modifying preview.
    phase=2;start(timerHandle);[out,fill,accepted]=wpDesignMeshDialog(v,f,'Cancel test',[20 15],0,false);stop(timerHandle);
    if ~isempty(failure),rethrow(failure);end
    assert(~accepted&&~fill&&isequal(out,v));
    % Import invokes the older scale/3-D rotation flow before placement.
    file=[tempname '.stl'];fileGuard=onCleanup(@()removeFile(file)); %#ok<NASGU>
    stlwrite(triangulation(f,v),file);phase=3;importStage=0;start(timerHandle);
    import=getappdata(win,'ImportSTL');accepted=import(file);stop(timerHandle);
    if ~isempty(failure),rethrow(failure);end
    assert(accepted&&numel(scene.Objects)==2&&scene.Objects{2}.FillEnabled);
    obj=scene.Objects{2};span=max(obj.Points)-min(obj.Points);
    fprintf('Imported mesh span: %.9g %.9g %.9g um\n',span);
    % Preserve the instrument's established X/Y button mapping in rotate3DGui.
    assert(max(abs(span-[20 60 80]))<1e-6,'Shared scaling/rotation convention did not apply');
    assert(abs(max(obj.Points(:,3))-123)<1e-8);
    assert(max(abs((min(obj.Points(:,1:2))+max(obj.Points(:,1:2)))/2-[70 -80]))<1e-8);
    disp('PASS: real Min/Max anchor controls, preserved height, mesh mode, staged XY/scale placement, Cancel, shared scale/3-D rotation import');
    function operate(~,~)
        try
            popup=findall(groot,'Tag','WPDesignMeshSetup');
            if ~isempty(popup)&&~isequal(getappdata(popup,'Ready'),true),return;end
            if phase<=2 && ~isempty(popup)
                x=findobj(popup,'Tag','DesignMeshX');y=findobj(popup,'Tag','DesignMeshY');s=findobj(popup,'Tag','DesignMeshScale');
                x.Value=100;y.Value=-200;s.Value=2;s.ValueChangedFcn(s,[]);
                if phase==1
                    pick=findobj(popup,'Tag','DesignMeshAnchor');pick.Value='max';pick.ValueChangedFcn(pick,[]);
                    z=findobj(popup,'Tag','DesignMeshZ');z.Value=-30;z.ValueChangedFcn(z,[]);
                    button=findobj(popup,'Tag','DesignMeshApply');
                else,button=findobj(popup,'Tag','DesignMeshCancel');end
                button.ButtonPushedFcn(button,[]);return;
            end
            if phase==3
                scaleFig=findall(groot,'Type','figure','Name','Confirm Scale');
                if ~isempty(scaleFig)&&importStage==0
                    if ~strcmp(get(scaleFig,'WaitStatus'),'waiting'),return;end
                    edits=findall(scaleFig,'Style','edit');positions=arrayfun(@(h)h.Position(2),edits);[~,order]=sort(positions,'descend');
                    edits(order(1)).String='80';edits(order(2)).String='';
                    set(scaleFig,'UserData','OK');uiresume(scaleFig);importStage=1;return;
                end
                rotate=findall(groot,'Type','figure','Name','Rotate: STL geometry');
                if ~isempty(rotate)&&importStage==1
                    if isempty(findobj(rotate,'Text','Apply')),return;end
                    button=findobj(rotate,'Text','X +90');button.ButtonPushedFcn(button,[]);
                    button=findobj(rotate,'Text','Apply');button.ButtonPushedFcn(button,[]);importStage=2;return;
                end
                if ~isempty(popup)&&importStage==2
                    x=findobj(popup,'Tag','DesignMeshX');y=findobj(popup,'Tag','DesignMeshY');x.Value=70;y.Value=-80;
                    pick=findobj(popup,'Tag','DesignMeshAnchor');pick.Value='max';pick.ValueChangedFcn(pick,[]);
                    z=findobj(popup,'Tag','DesignMeshZ');z.Value=123;z.ValueChangedFcn(z,[]);
                    button=findobj(popup,'Tag','DesignMeshApply');button.ButtonPushedFcn(button,[]);importStage=3;
                end
            end
        catch ME
            failure=ME;popup=findall(groot,'Tag','WPDesignMeshSetup');for fig=popup(:).',fig.UserData=true;end
            figs=findall(groot,'Type','figure','Name','Confirm Scale');delete(figs);
            figs=findall(groot,'Type','figure','Name','Rotate: STL geometry');delete(figs);
        end
    end
    function cleanup()
        delete(findall(groot,'Tag','WPDesignMeshSetup'));if isgraphics(win),delete(win);end
    end
end
function invoke(h,callback)
    if iscell(callback),feval(callback{1},h,[],callback{2:end});else,callback(h,[]);end
end
function stopTimer(t)
    if isvalid(t),stop(t);delete(t);end
end
function removeFile(file)
    if isfile(file),delete(file);end
end
