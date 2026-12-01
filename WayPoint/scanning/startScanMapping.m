function startScanMapping(hWP)
%STARTSCANMAPPING Robust playback of precomputed scan paths across tiles + Z levels.
% 19/02/2026 9:04
%
% Robustness features added:
%   - Handles single-tile or multi-tile stacks (scanPaths normalized to column)
%   - Skips empty tiles / missing Z-levels / missing paths gracefully
%   - Ensures each scan path has >= 2 points (prevents zero-length playback)
%   - Correct scan-time e+stimate consistent with playPreexistingPath resampling
%   - Resolves power from either hWP.Settings.Power_pct or Power_mW
%     (with Pockels calibration) and maps to PowerFrac robustly
%   - Z moves use moveSampleNoQuery and software-tracked stage Z (no anchoring)
%   - (Optional) Finds X/Y galvo resources by name, with fallback to indices 118/119
%   - Checks Z-level quantization (0.01 µm) and warns/rounds to nearest step

    % ---- make sure isPaused and isCancelled are both false
    hWP.isCancelled = false;
    hWP.isPaused = false;
    if isequal(getappdata(hWP.UIFigure,'WPStageScanActive'),true)
        error('WPStage:ScanActive','A WP stage scan is already active.');
    end
    setappdata(hWP.UIFigure,'WPStageScanActive',true);
    stageScanGuard = onCleanup(@()releaseStageScan(hWP)); %#ok<NASGU>
    setPauseButtonText(hWP, "Pause");
    syncZSliceSelectionFromUI(hWP);
    wpValidateMeshPlayback(hWP.hStacks);

    % ---- time estimate for entire stack (your existing helper)
    figure
    [allTime_min, sliceTimes_min] = estimateScanMapTime(hWP);
    runLog = initRunLog(hWP, allTime_min, sliceTimes_min);
    printImportAndPlanSummary(hWP, allTime_min);

    fprintf('Started at: %s\n', timeofday(datetime('now')));
    fprintf('Expected end: %s\n', timeofday(datetime('now')) + minutes(allTime_min));

    try
        % ---- stack + stage
        stack     = hWP.hStacks;
        stagePath = hWP.aPath.Coordinates;
        
        scanPaths = stack.ScanPaths(:);    % normalize to column cell array
        numTiles  = numel(scanPaths);

        % ---- beam + galvos
        beam = hWP.hSI.hScan2D.hBeams{1};
        [hX, hY] = getXYGalvos(hWP);
        if isempty(hX) || isempty(hY)
            error('Could not acquire X/Y galvo handles.');
        end

        % ---- playback parameters
        PDT_s = hWP.Settings.PixelDwellTime_ms / 1000;   % seconds
        beamWaistDiameter_um = hWP.Settings.BeamWaistDiameter_um; % µm
        rasterSpacing_um = wpRasterSpacingFromBeamWaist(beamWaistDiameter_um);
        leadS = 0.004;
        tailS = 0.002;

        % Pull latest UI values directly when fields exist.
        if isprop(hWP, 'Power_Pct_Edit_Field')
            hWP.Settings.Power_pct = hWP.Power_Pct_Edit_Field.Value;
        elseif isprop(hWP, 'Power_Edit_Field')
            hWP.Settings.Power_pct = hWP.Power_Edit_Field.Value;
        end
        if isprop(hWP, 'Power_mW_Edit_Field')
            hWP.Settings.Power_mW = hWP.Power_mW_Edit_Field.Value;
        end

        % ---- power resolve (pct or objective-exit mW) -> power fraction
        [Pf, resolvedPct, resolvedObj_mW] = resolvePowerFraction(hWP.Settings);
        hWP.Settings.Power_pct = resolvedPct;
        hWP.Settings.Power_mW = resolvedObj_mW;
        if isprop(hWP, 'Power_Pct_Edit_Field')
            hWP.Power_Pct_Edit_Field.Value = resolvedPct;
        elseif isprop(hWP, 'Power_Edit_Field')
            hWP.Power_Edit_Field.Value = resolvedPct;
        end
        if isprop(hWP, 'Power_mW_Edit_Field') && isfinite(resolvedObj_mW)
            hWP.Power_mW_Edit_Field.Value = resolvedObj_mW;
        end

        % ---- Z constraints
        zStep_um          = 0.01;     % quantization step
        zMaxDeltaGuard   = 800;     % absolute guardrail (µm)
        [scanPathFig, scanPathAx] = ensureScanPathAxes([], []);

        % ---- Anchor Z in ScanImage's queried, zeroed sample frame.
        maskZOffset_um = hWP.hMask.Position(3);
        zTracked_um = resolveTrackedStageZ(hWP);
        if ~isfinite(zTracked_um)
            error('Failed to initialize tracked Z from current stage state.');
        end
        syncStageZState(hWP, zTracked_um);

        [zFirstTarget_um, hasFirstTarget] = findFirstExecutableZTarget(hWP, scanPaths, stack, zStep_um, hWP.Settings.ZTraversalMode, maskZOffset_um);
        if hasFirstTarget
            startupDelta = abs(zTracked_um - zFirstTarget_um);
            if startupDelta >= zMaxDeltaGuard
                warning('WPScan:StartupZGuard', ...
                    ['Scan startup refused: Z stage move in ScanImage zeroed sample coordinates. ' ...
                     'Current Z %.2f um; first target Z %.2f um; delta %.2f um; limit < %.2f um. ' ...
                     'Check the ScanImage Z zero, mask Z offset, and planned layer Z values.'], ...
                    zTracked_um, zFirstTarget_um, startupDelta, zMaxDeltaGuard);
                runLog.counts.layersFailed = runLog.counts.layersFailed + 1;
                runLog.status = "aborted_guardrail";
                runLog.layers(end+1) = buildLayerRecord(0, 0, NaN, zFirstTarget_um, 0, NaN, 0, "z_guardrail_abort_startup", "Exceeded startup Z delta guard.", startupDelta); %#ok<AGROW>
                runLog.endedAt_local = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
                finalizeRunLog(hWP, runLog);
                return;
            end
        end

    % ============================================================
    % TILE LOOP
    % ============================================================
        for tileIdx = 1:numTiles

        if waitAtSafeBoundary(hWP)
            finalizeCancelledRun(hWP, runLog);
            return;
        end

        % ---- skip empty tile
        if tileIdx > numel(scanPaths) || isempty(scanPaths{tileIdx})
            fprintf('Tile %d empty, skipping.\n', tileIdx);
            continue;
        end

        % ---- move stage to tile
        try
            stageMoveId = goToStagePath(hWP, stagePath, tileIdx, true);
            wpWaitForStage(hWP, stageMoveId);
        catch ME
            warning('Stage move failed for Tile %d: %s', tileIdx, ME.message);
            runLog.events(end+1) = buildEvent('stage_move_failed', tileIdx, 0, ME.message); %#ok<AGROW>
            rethrow(ME); % Faults abort this run; never advance on uncertain XY.
        end

        % ---- Z levels for this tile
        if ~isprop(stack,'ArbitraryZs') || tileIdx > numel(stack.ArbitraryZs)
            fprintf('Tile %d has no Z levels.\n', tileIdx);
            continue;
        end

        zLevels = stack.ArbitraryZs{tileIdx}(:);
        if isempty(zLevels)
            fprintf('Tile %d has no Z levels.\n', tileIdx);
            continue;
        end

        % ---- quantize Z
        zQ = round(zLevels / zStep_um) * zStep_um;
        if any(abs(zQ - zLevels) > 1e-9)
            warning('Tile %d: rounding Z to %.3f µm grid.', tileIdx, zStep_um);
        end
        zLevels = zQ;

        % ---- scan paths for this tile
        tilePaths = scanPaths{tileIdx};
        if isrow(tilePaths), tilePaths = tilePaths.'; end
        if isprop(stack, 'ScanMeta') && numel(stack.ScanMeta) >= tileIdx && ~isempty(stack.ScanMeta{tileIdx})
            tileMeta = stack.ScanMeta{tileIdx};
            if isrow(tileMeta), tileMeta = tileMeta.'; end
        else
            tileMeta = cell(numel(tilePaths), 1);
        end

        % ---- enforce alignment
        n = min([numel(tilePaths), numel(zLevels), numel(tileMeta)]);
        tilePaths = tilePaths(1:n);
        tileMeta = tileMeta(1:n);
        zLevels   = zLevels(1:n);

        % Apply the inclusive slice-number range before traversal sorting.
        % Slice numbers always count low Z -> high Z, independently of the
        % chosen Deep/Superficial traversal direction.
        selected = getSelectedZSliceIndices(hWP, zLevels);
        tilePaths = tilePaths(selected);
        tileMeta = tileMeta(selected);
        zLevels = zLevels(selected);
        if isempty(zLevels)
            fprintf('Tile %d has no layers in the selected Z-slice range.\n', tileIdx);
            continue;
        end

        % ---- Z traversal order
        switch hWP.Settings.ZTraversalMode
            case "ascending"
                [zLevels, order] = sort(zLevels, 'ascend');
            case "descending"
                [zLevels, order] = sort(zLevels, 'descend');
            otherwise
                error('Invalid ZTraversalMode.');
        end
        tilePaths = tilePaths(order);
        tileMeta = tileMeta(order);
        % ========================================================
        % Z LOOP
        % ========================================================
            for zIdx = 1:numel(zLevels)
            if waitAtSafeBoundary(hWP)
                finalizeCancelledRun(hWP, runLog);
                return;
            end
            runLog.counts.layersAttempted = runLog.counts.layersAttempted + 1;

            if isempty(tilePaths{zIdx})
                runLog.counts.layersSkipped = runLog.counts.layersSkipped + 1;
                runLog.layers(end+1) = buildLayerRecord(tileIdx, zIdx, zLevels(zIdx), NaN, 0, NaN, 0, "empty_path", ""); %#ok<AGROW>
                continue;
            end

            zLocal = zLevels(zIdx);

            zWorld = zLocal + maskZOffset_um;
            zDelta = abs(zTracked_um - zWorld);

            
            % ---- guardrail
            if zDelta >= zMaxDeltaGuard
                warning('WPScan:LayerZGuard', ...
                    ['Z stage move refused at tile %d, layer %d (ScanImage zeroed sample frame). ' ...
                     'Current Z %.2f um; target Z %.2f um = local layer %.2f + mask offset %.2f um; ' ...
                     'delta %.2f um; limit < %.2f um.'], ...
                    tileIdx, zIdx, zTracked_um, zWorld, zLocal, maskZOffset_um, zDelta, zMaxDeltaGuard);
                runLog.counts.layersFailed = runLog.counts.layersFailed + 1;
                runLog.status = "aborted_guardrail";
                runLog.layers(end+1) = buildLayerRecord(tileIdx, zIdx, zLocal, zWorld, 0, NaN, 0, "z_guardrail_abort", "Exceeded Z delta guard.", zDelta); %#ok<AGROW>
                runLog.endedAt_local = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
                finalizeRunLog(hWP, runLog);
                return;
            end

            % ---- move Z
            moveErr = "";
            moveStart = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
            tic
            try
                hWP.hSI.hMotors.moveSample([NaN, NaN, zWorld], true);
            catch ME
                warning('Z move failed (Tile %d Z %d): %s', tileIdx, zIdx, ME.message);
                moveErr = string(ME.message);
                runLog.counts.layersFailed = runLog.counts.layersFailed + 1;
                runLog.layers(end+1) = buildLayerRecord(tileIdx, zIdx, zLocal, zWorld, 0, NaN, 0, "z_move_failed", moveErr, zDelta, moveStart, string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'))); %#ok<AGROW>
                continue;
            end
            moveElapsed = toc;
            zTracked_um = zWorld;
            syncStageZState(hWP, zTracked_um);

            fprintf("Time spent in motion: %.3f s\n", moveElapsed)

            % ---- XY path (translate AFTER Z success)
            rawPath = tilePaths{zIdx};
            layerMeta = tileMeta{zIdx};
            chunks = buildPlaybackChunks(rawPath, layerMeta, zLocal, 1e-9);
            scanMask = ~[chunks.isTravel];
            scanChunks = chunks(scanMask);

            if isempty(scanChunks)
                fprintf('Tile %d Z %d: path too short, skipping.\n', tileIdx, zIdx);
                runLog.counts.layersSkipped = runLog.counts.layersSkipped + 1;
                runLog.layers(end+1) = buildLayerRecord(tileIdx, zIdx, zLocal, zWorld, size(rawPath,1), NaN, 0, "path_too_short", "No playable scan segments were found.", zDelta); %#ok<AGROW>
                continue;
            end

            [x_um, y_um] = chunksToPlotXY(scanChunks);

            % ---- live XY path (replace previous Z layer plot)
            [scanPathFig, scanPathAx] = ensureScanPathAxes(scanPathFig, scanPathAx);
            cla(scanPathAx);
            plot(scanPathAx, x_um, y_um);
            title(scanPathAx, 'ScanPath');
            xlabel(scanPathAx, 'x (µm)');
            ylabel(scanPathAx, 'y (µm)');
            xlim(scanPathAx, [-500 500]);
            ylim(scanPathAx, [-500 500]);
            drawnow;

            % ---- time estimate
            totalLength_um = 0;
            for cIdx = 1:numel(chunks)
                segXY = chunks(cIdx).xy;
                if any(~isfinite(segXY(:))) || any(any(abs(segXY(:,1:2)) > 500))
                    error('WPScan:GalvoXYBounds', ...
                        ['Galvo XY scan trajectory rejected at tile %d, layer %d, segment %d ' ...
                         '(travel=%d; target Z %.2f um in ScanImage zeroed sample frame).\n' ...
                         'Trajectory coordinates supplied for tile-local galvo playback: ' ...
                         'X [%.3f, %.3f] um; Y [%.3f, %.3f] um. ' ...
                         'Each axis must be finite and within [-500, +500] um.\n' ...
                         'This limit applies to the XY scan trajectory before the playback offset [-55, +16] um, ' ...
                         'not stage XY tile centers or Z. No waveform was played for this layer.\n' ...
                         'Check that the scan geometry has been clipped to each tile and expressed relative to its center; ' ...
                         'planning stage tile centers alone does not split a whole-mesh trajectory.'], ...
                        tileIdx, zIdx, cIdx, chunks(cIdx).isTravel, zWorld, ...
                        min(segXY(:,1)), max(segXY(:,1)), min(segXY(:,2)), max(segXY(:,2)));
                end
                totalLength_um = totalLength_um + sum(hypot(diff(segXY(:,1)), diff(segXY(:,2))));
            end
            estimatedTime_s = (totalLength_um / rasterSpacing_um) * PDT_s + numel(chunks) * (leadS + tailS);

            fprintf('Tile %d Z %d   | Z=%.2f µm | %.3f s', ...
                    tileIdx, zIdx, zWorld, estimatedTime_s);

            % ---- execute scan
            scanStart = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
            status = "completed";
            errMsg = moveErr;
            cancelledDuringLayer = false;
            try
                %fprintf("Num chunk: %d\n",numel(chunks))
                for cIdx = 1:numel(chunks)
                    if waitAtSafeBoundary(hWP)
                        cancelledDuringLayer = true;
                        break;
                    end

                    segXY = chunks(cIdx).xy + [-55 16];
                    if size(segXY,1) < 2
                        continue;
                    end

                    if chunks(cIdx).isTravel
                        pfChunk = 0;
                    else
                        pfChunk = Pf;
                    end

                    % playPreexistingPath(hX, hY, segXY(:,1), segXY(:,2), PDT_s, ...
                    %     'BeamWaistDiameter_um', beamWaistDiameter_um, ...
                    %     'BeamHandle', beam, ...
                    %     'PowerFrac', pfChunk, ...
                    %     'StartHold_s', leadS, ...
                    %     'EndHold_s', tailS, ...
                    %     'ParkWhenDone', false);
                    segXY = flipud(segXY);
                    wpAssertStageAt(hWP,stagePath(tileIdx,1:2));
                    tic
                    playPreexistingPathSIStyle( ...
                         hX, hY, ...
                         segXY(:,1), segXY(:,2), ...
                         PDT_s, ...
                        'BeamWaistDiameter_um', beamWaistDiameter_um, ...
                        'BeamHandle', beam, ...
                        'PowerFrac', pfChunk, ...
                        'BlankSharpTurns', true, ...
                        'TurnBlank_s', 0.02e-3, ...
                        'LeadIn_s', 0, 'TailOut_s', 0, ...
                        'AllowUnsyncedBeam', true);
                    t_scan_time = toc;
                    fprintf('Tile %d, Z layer %d, XY playback %d/%d: elapsed %.3f s (includes waveform setup)\n', ...
                        tileIdx, zIdx, cIdx, numel(chunks), t_scan_time);

                    % Yield after every finite DAQ waveform so Pause and
                    % Cancel remain responsive within large Z layers.
                    drawnow;
                end
            catch ME
                if startsWith(ME.identifier,'WPStage:')
                    rethrow(ME);
                end
                fprintf('\n')
                warning('Scan failed (Tile %d Z %d): %s', tileIdx, zIdx, ME.message);
                status = "scan_failed";
                errMsg = string(ME.message);
                runLog.counts.layersFailed = runLog.counts.layersFailed + 1;
                runLog.layers(end+1) = buildLayerRecord(tileIdx, zIdx, zLocal, zWorld, size(rawPath,1), totalLength_um, estimatedTime_s, status, errMsg, zDelta, scanStart, string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS')), moveElapsed); %#ok<AGROW>
                continue;
            end
            if cancelledDuringLayer
                scanEnd = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
                runLog.layers(end+1) = buildLayerRecord(tileIdx, zIdx, zLocal, zWorld, ...
                    size(rawPath,1), totalLength_um, estimatedTime_s, "cancelled", ...
                    "Cancelled at a safe chunk boundary.", zDelta, scanStart, scanEnd, moveElapsed); %#ok<AGROW>
                finalizeCancelledRun(hWP, runLog);
                return;
            end
            scanEnd = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
            runLog.counts.layersCompleted = runLog.counts.layersCompleted + 1;
            runLog.layers(end+1) = buildLayerRecord(tileIdx, zIdx, zLocal, zWorld, size(rawPath,1), totalLength_um, estimatedTime_s, status, errMsg, zDelta, scanStart, scanEnd, moveElapsed); %#ok<AGROW>
            
            if waitAtSafeBoundary(hWP)
                finalizeCancelledRun(hWP, runLog);
                return;
            end

            % % ---- progress UI
            % try
            %     updateTimeProgressBar(hWP, tileIdx, zIdx, allTime_min, sliceTimes_min);
            % catch
            % end
            end
        end % Double counting tranlated positions with .txt files (at least known for scanpaths on Feb 22, 2026)
        runLog.status = "completed";
        runLog.endedAt_local = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
        finalizeRunLog(hWP, runLog);
    catch ME
        runLog.status = "error";
        runLog.events(end+1) = buildEvent('fatal_error', 0, 0, ME.message); %#ok<AGROW>
        runLog.endedAt_local = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
        finalizeRunLog(hWP, runLog);
        rethrow(ME);
    end
end


function releaseStageScan(app)
    if isvalid(app) && isgraphics(app.UIFigure)
        setappdata(app.UIFigure,'WPStageScanActive',false);
    end
end

% -------------------------------------------------------------------------
function [zWorld, tf] = findFirstExecutableZTarget(hWP, scanPaths, stack, zStep_um, zTraversalMode, maskZOffset_um)
    zWorld = NaN;
    tf = false;

    for tileIdx = 1:numel(scanPaths)
        tilePaths = scanPaths{tileIdx};
        if isempty(tilePaths)
            continue;
        end
        if isrow(tilePaths), tilePaths = tilePaths.'; end

        if ~isprop(stack, 'ArbitraryZs') || tileIdx > numel(stack.ArbitraryZs) || isempty(stack.ArbitraryZs{tileIdx})
            continue;
        end
        zLevels = stack.ArbitraryZs{tileIdx}(:);
        if isempty(zLevels)
            continue;
        end

        zLevels = round(zLevels / zStep_um) * zStep_um;
        n = min(numel(tilePaths), numel(zLevels));
        if n == 0
            continue;
        end
        tilePaths = tilePaths(1:n);
        zLevels = zLevels(1:n);

        selected = getSelectedZSliceIndices(hWP, zLevels);
        tilePaths = tilePaths(selected);
        zLevels = zLevels(selected);
        if isempty(zLevels)
            continue;
        end

        switch zTraversalMode
            case "ascending"
                [zLevels, order] = sort(zLevels, 'ascend');
            case "descending"
                [zLevels, order] = sort(zLevels, 'descend');
            otherwise
                error('Invalid ZTraversalMode.');
        end
        tilePaths = tilePaths(order);

        firstIdx = find(cellfun(@(p) ~isempty(p) && size(p,1) >= 2, tilePaths), 1, 'first');
        if isempty(firstIdx)
            continue;
        end

        zWorld = zLevels(firstIdx) + maskZOffset_um;
        tf = true;
        return;
    end
end

% -------------------------------------------------------------------------
function [hX, hY] = getXYGalvos(hWP)
%GETXYGALVOS Try name-based lookup, then fallback indices 118/119.

    hX = [];
    hY = [];

    % Attempt name-based search in resource store (preferred)
    try
        rs = hWP.hSI.hResourceStore.hResources;
        for k = 1:numel(rs)
            r = rs{k};
            if isempty(r) || ~isobject(r), continue; end

            % Many ScanImage resources have a "name" property
            nm = '';
            try nm = string(r.name); catch, end

            if contains(lower(nm), "x galvo")
                hX = r;
            elseif contains(lower(nm), "y galvo")
                hY = r;
            end
        end
    catch
        % ignore and fall back below
    end

    % Fallback to your known indices if needed
    if isempty(hX) || isempty(hY)
        try
            rs = hWP.hSI.hResourceStore.hResources;
            if isempty(hX) && numel(rs) >= 118, hX = rs{118}; end
            if isempty(hY) && numel(rs) >= 119, hY = rs{119}; end
        catch
        end
    end
end

function waitIfPaused(app)
% waitIfPaused  Yield to UI while paused, without blocking ScanImage
    didWarn = false;
    while app.isPaused
        if didWarn == false
            warning('Scan paused by user...')
            didWarn = true;
        end
        drawnow;      % allows Pause/Resume/Cancel callbacks to run
        pause(0.05);  % light throttle, not a hard block
    end
end

function tf = waitAtSafeBoundary(app)
% Process UI events and honor Pause/Cancel between finite DAQ chunks.
    drawnow;
    tf = isCancellationRequested(app);
    if tf
        setPauseButtonText(app, "Pause");
        return;
    end

    waitIfPaused(app);
    drawnow;
    tf = isCancellationRequested(app);
    if tf
        setPauseButtonText(app, "Pause");
    end
end

function tf = isCancellationRequested(app)
    tf = false;
    try
        tf = logical(app.isCancelled);
    catch
    end
end

function setPauseButtonText(app, value)
    try
        if isprop(app, 'Pause_Button') && ~isempty(app.Pause_Button) && isvalid(app.Pause_Button)
            app.Pause_Button.Text = value;
        end
    catch
    end
end

function finalizeCancelledRun(hWP, runLog)
    warning('Scan cancelled by user.');
    hWP.isPaused = false;
    setPauseButtonText(hWP, "Pause");
    runLog.status = "cancelled";
    runLog.events(end+1) = buildEvent('cancelled_by_user', 0, 0, ...
        'Cancellation honored at a safe playback boundary.');
    runLog.endedAt_local = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
    finalizeRunLog(hWP, runLog);
end

function runLog = initRunLog(hWP, allTime_min, sliceTimes_min)
    startedAt = datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS');
    runId = sprintf('scanrun_%s', datestr(startedAt, 'yyyymmdd_HHMMSS'));

    imported = struct('path', '', 'label', '');
    try
        if isappdata(hWP.UIFigure, 'WPImportedFilePath')
            imported.path = getappdata(hWP.UIFigure, 'WPImportedFilePath');
        end
        if isappdata(hWP.UIFigure, 'WPImportedFileLabel')
            imported.label = getappdata(hWP.UIFigure, 'WPImportedFileLabel');
        end
    catch
    end

    stackSummary = struct('numTiles', 0, 'zLayersPerTile', [], 'pointsPerTile', []);
    try
        scanPaths = hWP.hStacks.ScanPaths;
        stackSummary.numTiles = numel(scanPaths);
        zLayers = zeros(numel(scanPaths), 1);
        pts = zeros(numel(scanPaths), 1);
        for t = 1:numel(scanPaths)
            tile = scanPaths{t};
            if isempty(tile), continue; end
            zLayers(t) = numel(tile);
            for z = 1:numel(tile)
                if ~isempty(tile{z})
                    pts(t) = pts(t) + size(tile{z}, 1);
                end
            end
        end
        stackSummary.zLayersPerTile = zLayers;
        stackSummary.pointsPerTile = pts;
    catch
    end

    runLog = struct();
    runLog.runId = runId;
    runLog.status = "running";
    runLog.startedAt_local = char(startedAt);
    runLog.endedAt_local = '';
    runLog.duration_s = NaN;
    runLog.host = char(getenv('COMPUTERNAME'));
    if isempty(runLog.host)
        runLog.host = char(getenv('HOSTNAME'));
    end
    runLog.matlabVersion = version;
    runLog.estimatedTotalTime_min = allTime_min;
    runLog.estimatedSliceTimes_min = sliceTimes_min;
    runLog.settings = safeStruct(hWP.Settings);
    runLog.maskPosition_um = safeGetMaskPos(hWP);
    runLog.stagePath_um = safeGetStagePath(hWP);
    runLog.arbitraryZs_um = safeGetArbitraryZs(hWP);
    runLog.stackSummary = stackSummary;
    runLog.importedFile = imported;
    runLog.layers = repmat(buildLayerRecord(0,0,NaN,NaN,0,NaN,NaN,"","",""), 0, 1);
    runLog.events = repmat(buildEvent("init",0,0,""), 0, 1);
    runLog.counts = struct('tilesTotal', stackSummary.numTiles, 'layersAttempted', 0, ...
                           'layersCompleted', 0, 'layersSkipped', 0, 'layersFailed', 0);
end

function rec = buildLayerRecord(tileIdx, zIdx, zLocal, zWorld, nPts, pathLen, estTime, status, errMsg, zDelta, startStr, endStr, moveElapsed)
    if nargin < 10, zDelta = NaN; end
    if nargin < 11 || isempty(startStr), startStr = string(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS')); end
    if nargin < 12 || isempty(endStr), endStr = startStr; end
    if nargin < 13, moveElapsed = NaN; end

    rec = struct();
    rec.tileIdx = tileIdx;
    rec.zIdx = zIdx;
    rec.zLocal_um = zLocal;
    rec.zWorld_um = zWorld;
    rec.pathPointCount = nPts;
    rec.pathLength_um = pathLen;
    rec.estimatedTime_s = estTime;
    rec.status = char(status);
    rec.error = char(errMsg);
    rec.zMoveDelta_um = zDelta;
    rec.zMoveTime_s = moveElapsed;
    rec.startedAt_local = char(startStr);
    rec.endedAt_local = char(endStr);
end

function evt = buildEvent(kind, tileIdx, zIdx, message)
    evt = struct();
    evt.time_local = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
    evt.kind = char(kind);
    evt.tileIdx = tileIdx;
    evt.zIdx = zIdx;
    evt.message = char(message);
end

function s = safeStruct(v)
    if isstruct(v)
        s = v;
    else
        s = struct();
    end
end

function p = safeGetMaskPos(hWP)
    p = [NaN NaN NaN];
    try
        p = hWP.hMask.Position;
    catch
    end
end

function z_um = resolveTrackedStageZ(hWP)
    % A cached WP Z can predate ScanImage's user zero. Never fall back to it:
    % scan targets and moveSample both use the zeroed sample coordinate frame.
    z_um = wpGetTrackedZ(hWP);
end

function syncStageZState(hWP, z_um)
    try
        if ~isprop(hWP, 'hStage') || isempty(hWP.hStage)
            return;
        end
        pos = hWP.hStage.Position;
        if isnumeric(pos) && numel(pos) >= 3 && isfinite(z_um)
            pos(3) = double(z_um);
            hWP.hStage.Position = pos;
        end
    catch
        % Non-fatal for scan execution.
    end
end

function [fig, ax] = ensureScanPathAxes(fig, ax)
    if nargin < 1 || isempty(fig) || ~isgraphics(fig) || ...
       nargin < 2 || isempty(ax) || ~isgraphics(ax, 'axes')
        fig = figure('Name', 'ScanPath', 'NumberTitle', 'off');
        ax = axes(fig);
    end
    title(ax, 'ScanPath');
    xlabel(ax, 'x (µm)');
    ylabel(ax, 'y (µm)');
    xlim(ax, [-500 500]);
    ylim(ax, [-500 500]);
end

function [xAll, yAll] = chunksToPlotXY(chunks)
    xAll = [];
    yAll = [];
    for i = 1:numel(chunks)
        segXY = chunks(i).xy;
        if size(segXY,1) < 2
            continue;
        end
        xAll = [xAll; segXY(:,1); nan]; %#ok<AGROW>
        yAll = [yAll; segXY(:,2); nan]; %#ok<AGROW>
    end
    if ~isempty(xAll)
        xAll(end) = [];
        yAll(end) = [];
    end
end

function p = safeGetStagePath(hWP)
    p = [];
    try
        p = hWP.aPath.Coordinates;
    catch
    end
end

function z = safeGetArbitraryZs(hWP)
    z = {};
    try
        z = hWP.hStacks.ArbitraryZs;
    catch
    end
end

function printImportAndPlanSummary(hWP, estTotal_min)
    try
        stack = hWP.hStacks;
    catch
        return;
    end

    if isempty(stack)
        return;
    end

    if isprop(stack, 'LastImportStats') && isstruct(stack.LastImportStats) ...
            && isfield(stack.LastImportStats, 'source') && strcmpi(stack.LastImportStats.source, 'gcode')
        s = stack.LastImportStats;
        fprintf('[Import Stats] source=%s | moves=%d | extrusion=%d | travel=%d | travel-hops=%d\n', ...
            s.source, getStructInt(s, 'numMoves'), getStructInt(s, 'numExtrusionMoves'), ...
            getStructInt(s, 'numTravelMoves'), getStructInt(s, 'numTravelHopMoves'));
        fprintf('[Import Stats] length um: total=%.3f | extrusion=%.3f | travel=%.3f\n', ...
            getStructNum(s, 'totalLength_um'), getStructNum(s, 'extrusionLength_um'), getStructNum(s, 'travelLength_um'));
    end

    plan = summarizePlaybackPlan(hWP);
    fprintf('[Scan Plan] tiles=%d | layers=%d | chunks=%d (scan=%d, travel=%d)\n', ...
        plan.tiles, plan.layers, plan.totalChunks, plan.scanChunks, plan.travelChunks);
    fprintf('[Scan Plan] length um: total=%.3f | scan=%.3f | travel=%.3f\n', ...
        plan.totalLength_um, plan.scanLength_um, plan.travelLength_um);
    fprintf('[Scan Plan] estimate min: sample=%.3f | chunk-overhead=%.3f | total=%.3f (stack-estimator=%.3f)\n', ...
        plan.sampleTime_min, plan.overheadTime_min, plan.estimatedTotal_min, estTotal_min);
end

function out = summarizePlaybackPlan(hWP)
    out = struct( ...
        'tiles', 0, ...
        'layers', 0, ...
        'totalChunks', 0, ...
        'scanChunks', 0, ...
        'travelChunks', 0, ...
        'totalLength_um', 0, ...
        'scanLength_um', 0, ...
        'travelLength_um', 0, ...
        'sampleTime_min', 0, ...
        'overheadTime_min', 0, ...
        'estimatedTotal_min', 0);

    stack = hWP.hStacks;
    if isempty(stack) || ~isprop(stack, 'ScanPaths') || isempty(stack.ScanPaths)
        return;
    end

    scanPaths = stack.ScanPaths(:);
    out.tiles = numel(scanPaths);
    hasMeta = isprop(stack, 'ScanMeta') && ~isempty(stack.ScanMeta);

    PDT_s = hWP.Settings.PixelDwellTime_ms / 1000;
    beamWaistDiameter_um = hWP.Settings.BeamWaistDiameter_um;
    rasterSpacing_um = wpRasterSpacingFromBeamWaist(beamWaistDiameter_um);
    leadS = 0.004;
    tailS = 0.002;

    for tileIdx = 1:numel(scanPaths)
        tilePaths = scanPaths{tileIdx};
        if isempty(tilePaths)
            continue;
        end
        if isrow(tilePaths), tilePaths = tilePaths.'; end

        if hasMeta && numel(stack.ScanMeta) >= tileIdx && ~isempty(stack.ScanMeta{tileIdx})
            tileMeta = stack.ScanMeta{tileIdx};
            if isrow(tileMeta), tileMeta = tileMeta.'; end
        else
            tileMeta = cell(numel(tilePaths), 1);
        end

        if ~isprop(stack, 'ArbitraryZs') || numel(stack.ArbitraryZs) < tileIdx || isempty(stack.ArbitraryZs{tileIdx})
            zLevels = zeros(numel(tilePaths), 1);
        else
            zLevels = stack.ArbitraryZs{tileIdx};
        end
        zLevels = zLevels(:);

        numZ = min([numel(tilePaths), numel(tileMeta), numel(zLevels)]);
        tilePaths = tilePaths(1:numZ);
        tileMeta = tileMeta(1:numZ);
        zLevels = zLevels(1:numZ);
        selected = getSelectedZSliceIndices(hWP, zLevels);
        tilePaths = tilePaths(selected);
        tileMeta = tileMeta(selected);
        zLevels = zLevels(selected);
        for zIdx = 1:numel(zLevels)
            pathXY = tilePaths{zIdx};
            if isempty(pathXY) || size(pathXY,1) < 2
                continue;
            end

            chunks = buildPlaybackChunks(pathXY, tileMeta{zIdx}, zLevels(zIdx), 1e-9);
            if isempty(chunks)
                continue;
            end

            out.layers = out.layers + 1;
            for cIdx = 1:numel(chunks)
                seg = chunks(cIdx).xy;
                if size(seg,1) < 2
                    continue;
                end
                d = sum(hypot(diff(seg(:,1)), diff(seg(:,2))));
                out.totalChunks = out.totalChunks + 1;
                out.totalLength_um = out.totalLength_um + d;
                if chunks(cIdx).isTravel
                    out.travelChunks = out.travelChunks + 1;
                    out.travelLength_um = out.travelLength_um + d;
                else
                    out.scanChunks = out.scanChunks + 1;
                    out.scanLength_um = out.scanLength_um + d;
                end
            end
        end
    end

    sampleTime_s = (out.totalLength_um / rasterSpacing_um) * PDT_s;
    overhead_s = out.totalChunks * (leadS + tailS);
    out.sampleTime_min = sampleTime_s / 60;
    out.overheadTime_min = overhead_s / 60;
    out.estimatedTotal_min = (sampleTime_s + overhead_s) / 60;
end

function n = getStructNum(s, field)
    n = NaN;
    if isfield(s, field) && isnumeric(s.(field)) && isscalar(s.(field)) && isfinite(s.(field))
        n = double(s.(field));
    end
end

function n = getStructInt(s, field)
    n = 0;
    if isfield(s, field) && isnumeric(s.(field)) && isscalar(s.(field)) && isfinite(s.(field))
        n = round(double(s.(field)));
    end
end

function [powerFrac, resolvedPct, resolvedObj_mW] = resolvePowerFraction(settings)
    pct = getSettingScalar(settings, 'Power_pct', NaN);
    obj_mW = getSettingScalar(settings, 'Power_mW', NaN);

    hasPct = isfinite(pct);
    hasObj = isfinite(obj_mW);

    if hasObj
        if ~isfield(settings, 'PockelsCalibration') || ~isstruct(settings.PockelsCalibration) || isempty(fieldnames(settings.PockelsCalibration))
            error('Power_mW requested but Settings.PockelsCalibration is missing. Run pockelsCellPowerCalibration first.');
        end
        pct = objectivePower_mWToPercent(settings.PockelsCalibration, obj_mW);
        hasPct = true;
    end

    if ~hasPct
        error('Neither Settings.Power_pct nor calibrated Settings.Power_mW is available.');
    end

    resolvedPct = max(0, min(100, double(pct)));
    powerFrac = resolvedPct / 100;

    if hasObj
        resolvedObj_mW = double(obj_mW);
    else
        resolvedObj_mW = percentToObjectivePower_mW(settings, resolvedPct);
    end
end

function mW = percentToObjectivePower_mW(settings, pct)
    mW = NaN;
    if ~isfield(settings, 'PockelsCalibration') || ~isstruct(settings.PockelsCalibration)
        return;
    end
    c = settings.PockelsCalibration;
    try
        if isfield(c, 'percentToPowerObjective_mW') && isa(c.percentToPowerObjective_mW, 'function_handle')
            mW = double(c.percentToPowerObjective_mW(pct));
            return;
        end
        if isfield(c, 'A') && isfield(c, 'omega') && isfield(c, 'phi') && isfield(c, 'D') && isfield(c, 'powerEfficiency')
            powerW = c.A .* sin(c.omega .* pct + c.phi) + c.D;
            mW = double((powerW ./ c.powerEfficiency) * 1e3);
        end
    catch
        mW = NaN;
    end
end

function pct = objectivePower_mWToPercent(cal, obj_mW)
    obj_W = obj_mW / 1e3;
    if isfield(cal, 'powerObjective_WToPercent') && isa(cal.powerObjective_WToPercent, 'function_handle')
        pct = double(cal.powerObjective_WToPercent(obj_W));
        return;
    end
    if isfield(cal, 'objectivePowerToPCPower') && isa(cal.objectivePowerToPCPower, 'function_handle') && ...
       isfield(cal, 'powerToPercent') && isa(cal.powerToPercent, 'function_handle')
        pcW = cal.objectivePowerToPCPower(obj_W);
        pct = double(cal.powerToPercent(pcW));
        return;
    end
    req = {'A','omega','phi','D','powerEfficiency'};
    for i = 1:numel(req)
        if ~isfield(cal, req{i})
            error('PockelsCalibration is missing "%s".', req{i});
        end
    end
    pcW = obj_W * cal.powerEfficiency;
    pct = powerToPercentFromParams(pcW, cal.A, cal.omega, cal.phi, cal.D);
end

function val = getSettingScalar(settings, fieldName, fallback)
    val = fallback;
    if isstruct(settings) && isfield(settings, fieldName)
        v = settings.(fieldName);
        if isnumeric(v) && isscalar(v) && isfinite(v)
            val = double(v);
        end
    end
end

function percent = powerToPercentFromParams(power, A, omega, phi, D)
    if abs(A) < eps
        error('Calibration amplitude is too small; inversion is ill-defined.');
    end
    if abs(omega) < eps
        error('Calibration omega is too small; inversion is ill-defined.');
    end

    Pmin = D - abs(A);
    Pmax = D + abs(A);
    tol = 1e-9;
    if any(power < (Pmin - tol) | power > (Pmax + tol))
        error('Requested power outside calibrated downstream range [%.6g, %.6g] W.', Pmin, Pmax);
    end

    power = power(:);
    percent = zeros(size(power));
    period = abs(2 * pi / omega);

    for i = 1:numel(power)
        s = (power(i) - D) / A;
        s = min(max(s, -1), 1);
        alpha = asin(s);

        b1 = (alpha - phi) / omega;
        b2 = (pi - alpha - phi) / omega;

        nMin = floor((0 - max([b1 b2])) / period) - 1;
        nMax = ceil((100 - min([b1 b2])) / period) + 1;
        k = nMin:nMax;

        candidates = [b1 + k * period, b2 + k * period];
        inRange = candidates >= 0 & candidates <= 100;
        candidates = candidates(inRange);

        if isempty(candidates)
            wrapped = mod([b1 b2], period);
            candidates = wrapped;
            inRange = candidates >= 0 & candidates <= 100;
            candidates = candidates(inRange);
        end

        if isempty(candidates)
            error('No valid percent solution found in [0, 100] for requested power.');
        end

        modeled = A .* sin(omega .* candidates + phi) + D;
        [~, idx] = min(abs(modeled - power(i)));
        percent(i) = candidates(idx);
    end

    percent = double(percent(1));
end

function finalizeRunLog(hWP, runLog)
    try
        if isempty(runLog.endedAt_local)
            runLog.endedAt_local = char(datetime('now', 'Format', 'yyyy-MM-dd HH:mm:ss.SSS'));
        end
        t0 = datetime(runLog.startedAt_local, 'InputFormat', 'yyyy-MM-dd HH:mm:ss.SSS');
        t1 = datetime(runLog.endedAt_local, 'InputFormat', 'yyyy-MM-dd HH:mm:ss.SSS');
        runLog.duration_s = seconds(t1 - t0);

        if strcmp(runLog.status, "running")
            runLog.status = "completed";
        end

        try
            runLog.finalMotorPosition_um = hWP.hSI.hMotors.samplePosition;
        catch
            runLog.finalMotorPosition_um = [NaN NaN NaN];
        end

        out = wpWriteScanRunArtifacts(hWP, runLog);
        if out.ok
            fprintf('[WP Log] Summary: %s\n', out.paths.summaryTxt);
            fprintf('[WP Log] Metadata: %s\n', out.paths.metadataJson);
            fprintf('[WP Log] Layers: %s\n', out.paths.layersCsv);
            fprintf('[WP Log] ScanPaths snapshot: %s\n', out.paths.scanPathsSnapshot);
        else
            warning('[WP Log] Failed to write run artifacts: %s', out.message);
        end
    catch ME
        warning('[WP Log] finalizeRunLog failed: %s', ME);
    end
end
