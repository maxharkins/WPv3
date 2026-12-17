function wpConfigureMosaic(app)
    if isequal(getappdata(app.UIFigure,'WPScanRunning'),true), return; end

    try
        roi=drawrectangle(app.SceneAxes,'Color',[0 .65 .4]);
        guard=onCleanup(@()deleteROI(roi)); %#ok<NASGU>
        position=roi.Position;
        if any(position(3:4)<=0), return; end
        region=[position(1:2) position(1:2)+position(3:4)];
        answer=inputdlg({'Tile overlap (um)'},'Mosaic overlap',[1 40],{'20'});
        if isempty(answer), return; end
        plan=wpBuildMosaicPlan(app,region,str2double(answer{1}));
        setappdata(app.UIFigure,'WPMosaicPlan',plan);
        delete(findall(app.SceneAxes,'Tag','WPMosaicGuide'));
        hold(app.SceneAxes,'on');
        for tile=reshape(plan.Tiles,1,[])
            rectangle(app.SceneAxes,'Position',[tile.XY-plan.FieldSize_um/2 repmat(plan.FieldSize_um,1,2)], ...
                'EdgeColor',[0 .65 .4],'LineStyle',':','Tag','WPMosaicGuide','HitTest','off');
        end
        app.ShowGuidesCheckBox.Value=true; wpRefreshMosaicImages(app);
        app.ScanStatusLabel.Text=sprintf('Mosaic ready: %d XY tiles. Grab Mosaic uses ScanImage settings and saves automatically.',numel(plan.Tiles));
    catch err
        uialert(app.UIFigure,err.message,'Mosaic setup');
    end
end
function deleteROI(roi)
    if isvalid(roi), delete(roi); end
end
