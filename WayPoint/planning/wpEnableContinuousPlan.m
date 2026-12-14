function plan=wpEnableContinuousPlan(plan)
% One beam-on waveform per field/Z; geometry caches remain immutable.
    if isfield(plan.Config,'ScanSpeed_mm_s')
        speed=plan.Config.ScanSpeed_mm_s;
    else
        speed=plan.Sampling_um/(1000*plan.Config.Dwell_s);
    end
    validateattributes(speed,{'numeric'},{'scalar','positive','finite'});
    plan.Config.ContinuousFill=true;
    for t=1:numel(plan.Tiles)
        plan.Tiles(t).ContinuousScanSpeed_mm_s=speed;
        if ~isfield(plan.Tiles,'ContinuousRasterRows')||isempty(plan.Tiles(t).ContinuousRasterRows)
            plan.Tiles(t).ContinuousRasterRows= ...
                (~isfield(plan.Tiles,'StrokePaths')||isempty(plan.Tiles(t).StrokePaths))&& ...
                (~isfield(plan.Tiles,'LayerFiles')||isempty(plan.Tiles(t).LayerFiles));
        end
    end
    plan.Strokes=sum(arrayfun(@(t)numel(t.Z),plan.Tiles));
    plan.Description=regexprep(plan.Description,'; blanked between[^;]*','');
    if ~contains(plan.Description,'beam-on connectors')
        plan.Description=[plan.Description '; beam-on connectors at 1000 mm/s within each field/Z'];
    end
end
