function recipe=wpDesignScanRecipe(settings,defaults)
    base=struct('ScanSpeed_mm_s',80,'Power_pct',20,'XYResolution_um',.8,'ZStep_um',2,'TileOverlap_um',10);
    if nargin<2,defaults=struct;end
    defaults=convert(defaults,base);
    names=fieldnames(base);
    for k=1:numel(names)
        name=names{k};if isfield(defaults,name),base.(name)=defaults.(name);end
    end
    settings=convert(settings,base);recipe=base;
    for k=1:numel(names)
        name=names{k};if isfield(settings,name),recipe.(name)=settings.(name);end
    end
    validateattributes(recipe.ScanSpeed_mm_s,{'numeric'},{'scalar','real','finite','positive'});
    validateattributes(recipe.XYResolution_um,{'numeric'},{'scalar','real','finite','positive'});
end
function settings=convert(settings,base)
    if isfield(settings,'ScanSpeed_mm_s'),return;end
    spacing=base.XYResolution_um;
    if isfield(settings,'XYResolution_um'),spacing=settings.XYResolution_um;end
    if isfield(settings,'PDT_ms'),settings.ScanSpeed_mm_s=spacing/settings.PDT_ms;
    elseif isfield(settings,'Dwell_s'),settings.ScanSpeed_mm_s=spacing/(1000*settings.Dwell_s);end
end
