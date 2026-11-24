function refreshPlot(hWP)
    % Instrument full scene rebuilds so telemetry tests can prove this stays flat.
    rebuildClock = tic;
    rebuildCount = getappdata(hWP.UIFigure,'WPFullPlotRebuildCount');
    if isempty(rebuildCount), rebuildCount = 0; end
    setappdata(hWP.UIFigure,'WPFullPlotRebuildCount',rebuildCount+1);
    cla(hWP.Axes_XYZ);
    hold(hWP.Axes_XYZ, 'on');
    
    hWP.hStage = hWP.hStage.UpdateStagePlot(hWP);

    if isa(hWP.hMask, 'Mask')
        hWP.hMask = hWP.hMask.UpdateGeometry();
        hWP.hMask = hWP.hMask.PlotGeometry(hWP);
    end

    hWP.aPath.Plot = hWP.aPath.Replot(hWP);
    %hWP.iPath.Plot = hWP.iPath.Replot(hWP);
    setappdata(hWP.UIFigure,'WPLastFullPlotRebuild_ms',1000*toc(rebuildClock));

end

function plotPath(obj, wellIdx)
    coords = obj.aPath.Coordinates;
    if ~isempty(coords)
        obj.aPath.Plot = plot3(obj.Axes_XYZ, ...
            coords(:,1), coords(:,2), coords(:,3), ...
            '.', 'Color', 'k', 'LineWidth', .5 ...
        );
    end
end
