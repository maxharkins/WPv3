function initializeApp(hWP)
    hWP.plotAxes.plotStyle.stage2D = {'EdgeColor', 'g', 'LineWidth', 2};
    hWP.plotAxes.plotStyle.stage3D = {'Color', 'g', 'LineWidth', 4};
    hWP.plotAxes.plotStyle.nodes   = {'Color', 'r', 'LineStyle', 'none', 'Marker', '.'};
    hWP.plotAxes.plotStyle.path    = {'Color', 'k', 'LineStyle', 'none', 'Marker', 'o'};
    hWP.plotAxes.axisLimits        = struct('XY', [], 'YZ', [], 'ZX', []);
    

    % SETTINGS:
    hWP.Settings.ZoomFactor             = hWP.Zoom_Factor_Spinner.Value;
    hWP.Settings.FOVSize_um             = zoom2microns(hWP.Settings.ZoomFactor);
    hWP.Settings.TileOverlap_um         = hWP.Tile_Overlap_Edit_Field.Value;
    hWP.Settings.MeshOverlapExposure    = 'configured';
    if isprop(hWP, 'Power_Pct_Edit_Field')
        hWP.Settings.Power_pct = hWP.Power_Pct_Edit_Field.Value;
    elseif isprop(hWP, 'Power_Edit_Field')
        hWP.Settings.Power_pct = hWP.Power_Edit_Field.Value;
    else
        hWP.Settings.Power_pct = NaN;
    end
    if isprop(hWP, 'Power_mW_Edit_Field')
        hWP.Settings.Power_mW = hWP.Power_mW_Edit_Field.Value;
    else
        hWP.Settings.Power_mW = NaN;
    end
    hWP.Settings.PockelsCalibration     = struct();
    hWP.Settings.PixelDwellTime_ms      = hWP.Pixel_Dwell_Time_Edit_Field.Value;
    hWP.Settings.QuantFactorXY_um       = hWP.XY_Quant_Factor_Edit_Field.Value;
    hWP.Settings.QuantFactorZ_um        = hWP.Z_Quant_Factor_Edit_Field.Value;
    hWP.Settings.BeamWaistDiameter_um   = hWP.Beam_Waist_Diameter_Edit_Field.Value;
    hWP.Settings.FramesPerSlice         = 1;
    hWP.Settings.ZTraversalMode         = queryZTraversalMode(hWP);

    init3Dplot(hWP);
    
    hWP.hStage = Stage(hWP, [NaN NaN 0]);
    
    hWP.hSI = evalin('base', 'hSI');
    hWP.hSICtl = evalin('base', 'hSICtl');
    try
        zNow = double(hWP.hSI.hMotors.samplePosition(3));
        if isfinite(zNow)
            hWP.hStage.Position(3) = zNow;
        end
    catch
        % Leave default stage Z at 0 if ScanImage motor query is unavailable.
    end

    % COM5 belongs exclusively to the standalone service. WP never opens it.
    hWP.serialPort = struct(); % Retain the existing App Designer property.
    hWP.hStacks = Stacks.empty;
    
    hWP.hStacks = Stacks;
    hWP.hMask = Mask();
    hWP.aPath = Path();
    hWP.iPath = Path();

    % Optional execution-time slice filter. It defaults to all slices and
    % is kept outside the saved App Designer component schema.
    hWP.Settings.ZSliceSelection = struct( ...
        'Enabled', false, 'FirstIndex', 1, 'LastIndex', Inf);
    setupZSliceSelectionUI(hWP);
    setupLineScanResumeUI(hWP);


    hWP.slices = struct( ...
        'nodes', struct('XY',[], 'YZ',[], 'ZX',[]), ...
        'plot',  struct('XY',[], 'YZ',[], 'ZX',[])  ...
    );

    hWP.plotAxes.plotStyle.stage2D = {'EdgeColor', 'g', 'LineWidth', 2};
    hWP.plotAxes.plotStyle.stage3D = {'Color', 'g', 'LineWidth', 4};
    hWP.plotAxes.plotStyle.nodes   = {'Color', 'r', 'LineStyle', 'none', 'Marker', '.'};
    hWP.plotAxes.plotStyle.path    = {'Color', 'k', 'LineStyle', 'none', 'Marker', '.'};
    hWP.plotAxes.axisLimits        = struct('XY', [], 'YZ', [], 'ZX', []);
    init3Dplot(hWP);


   
    refreshPlot(hWP);
    axis(hWP.Axes_XYZ, 'equal');
    wpInitializeStageClient(hWP);
    designMenu=uimenu(hWP.UIFigure,'Text','Design');
    uimenu(designMenu,'Text','Design workspace…', ...
        'MenuSelectedFcn',@(~,~)wpOpenDesignWorkspace(hWP));
    uimenu(designMenu,'Text','STL ablation overlap…', ...
        'MenuSelectedFcn',@(~,~)wpOpenMeshExposureSettings(hWP));
    if isprop(hWP,'Extrusion_Grid_2')
        channelButton=uibutton(hWP.Extrusion_Grid_2,'Text','Two-point channel ablation...', ...
            'ButtonPushedFcn',@(~,~)wpOpenChannelPlanner(hWP));
        channelButton.Layout.Row=2;
        channelButton.Layout.Column=[1 2];
    end
end
