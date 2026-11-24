function target = wpParseStageTarget(text,current)
% Accept a full readout, pair, or a single named axis; retain the other axis.
    number='([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)';
    text=regexprep(char(text),'\|.*$','');
    target=current(:).';
    pairs=regexpi(text,['([XY])\s*[:=]?\s*' number],'tokens');
    if ~isempty(pairs)
        seen=[];
        for k=1:numel(pairs)
            axis=1+strcmpi(pairs{k}{1},'Y');
            if ismember(axis,seen),error('WPStage:Input','Enter each axis only once.');end
            seen(end+1)=axis;target(axis)=str2double(pairs{k}{2}); %#ok<AGROW>
        end
        remainder=regexprep(text,['[XYxy]\s*[:=]?\s*' number],'');
        remainder=regexprep(remainder,'(?i)um','');
        remainder=regexprep(remainder,'[,;]','');
        if ~isempty(strtrim(remainder)),error('WPStage:Input','Use X=8356, Y=-8839, or X 8356 Y -8839.');end
    else
        tokens=regexp(text,['^\s*\(?\s*' number '\s*[, ]\s*' number '\s*\)?\s*$'],'tokens','once');
        if isempty(tokens),error('WPStage:Input','Enter X=8356, Y=-8839, or (8356,-8839).');end
        target=[str2double(tokens{1}),str2double(tokens{2})];
    end
    validateattributes(target,{'numeric'},{'real','finite','numel',2});
end
