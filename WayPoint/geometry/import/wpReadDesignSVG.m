function outlines=wpReadDesignSVG(path)
% Explicit subset: untransformed, closed straight-edge outlines. Reject other
% geometry instead of silently changing the requested ablation footprint.
    source=fileread(path);
    if ~isempty(regexpi(source,'<!DOCTYPE|<!ENTITY','once'))
        error('WPDesign:SVG','SVG document declarations are not supported.');
    end
    doc=xmlread(path);nodes=doc.getElementsByTagName('*');outlines={};
    for i=0:nodes.getLength-1
        node=nodes.item(i);tag=char(node.getNodeName);tag=regexprep(tag,'^.*:','');
        if node.hasAttribute('transform')
            error('WPDesign:SVG','Apply SVG transforms before importing.');
        end
        switch tag
            case {'svg','g','title','desc','metadata'},continue;
            case {'polygon','polyline'}
                nums=numbers(char(node.getAttribute('points')));
                if mod(numel(nums),2)~=0,error('WPDesign:SVG','Invalid point list.');end
                xy=reshape(nums,2,[]).';
                if strcmp(tag,'polyline')&&(isempty(xy)||norm(xy(1,:)-xy(end,:))>1e-8)
                    error('WPDesign:SVG','Open polylines must be converted to closed outlines.');
                end
            case 'rect'
                if node.hasAttribute('rx')||node.hasAttribute('ry'),error('WPDesign:SVG','Convert rounded rectangles to outlines.');end
                x=attribute(node,'x',0);y=attribute(node,'y',0);w=attribute(node,'width',NaN);h=attribute(node,'height',NaN);
                if ~isfinite(w)||~isfinite(h)||w<=0||h<=0,error('WPDesign:SVG','Rectangle size must be positive unitless SVG coordinates.');end
                xy=[x y;x+w y;x+w y+h;x y+h];
            case 'path'
                xy=pathPoints(char(node.getAttribute('d')));
            otherwise
                error('WPDesign:SVG','Unsupported SVG element <%s>. Use closed polygons or straight M/L/H/V/Z paths; flatten curves and remove styling/definitions first.',tag);
        end
        if size(xy,1)<3||any(~isfinite(xy),'all'),error('WPDesign:SVG','Invalid closed outline.');end
        outlines{end+1}=xy; %#ok<AGROW>
    end
    if isempty(outlines),error('WPDesign:SVG','No closed outlines found.');end
end
function v=attribute(node,key,fallback)
    if node.hasAttribute(key),v=str2double(char(node.getAttribute(key)));else,v=fallback;end
end
function v=numbers(text)
    pattern='[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?';
    remainder=regexprep(text,pattern,'');
    if ~isempty(strtrim(strrep(remainder,',',' '))),error('WPDesign:SVG','Unsupported SVG number or unit.');end
    v=str2double(regexp(text,pattern,'match'));
end
function xy=pathPoints(d)
    if ~isempty(regexpi(d,'[acqst]','once')),error('WPDesign:SVG','Flatten SVG curves into line segments before import.');end
    tokens=regexp(d,'[A-Za-z]|[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?','match');
    residue=regexprep(d,'[MmLlHhVvZz]|[-+]?(?:\d*\.\d+|\d+\.?\d*)(?:[eE][-+]?\d+)?','');
    if ~isempty(strtrim(strrep(residue,',',' '))),error('WPDesign:SVG','Unsupported SVG path syntax.');end
    xy=zeros(0,2);current=[0 0];command='';i=1;closed=false;
    while i<=numel(tokens)
        if isletter(tokens{i})
            command=tokens{i};i=i+1;
            if any(command=='Zz'),closed=true;if i<=numel(tokens),error('WPDesign:SVG','Compound paths are not supported; separate the outlines.');end;break;end
        end
        if isempty(command)||~any(command=='MmLlHhVv'),error('WPDesign:SVG','Unsupported path command.');end
        if any(command=='Mm')&&~isempty(xy),error('WPDesign:SVG','Separate compound paths before import.');end
        count=1+any(command=='MmLl');
        if i+count-1>numel(tokens)||any(cellfun(@(t)isletter(t(1)),tokens(i:i+count-1))),error('WPDesign:SVG','Incomplete SVG path.');end
        v=str2double(tokens(i:i+count-1));i=i+count;
        relative=command==lower(command);
        switch upper(command)
            case {'M','L'},if relative,current=current+v;else,current=v;end
            case 'H',if relative,current(1)=current(1)+v;else,current(1)=v;end
            case 'V',if relative,current(2)=current(2)+v;else,current(2)=v;end
        end
        xy(end+1,:)=current; %#ok<AGROW>
        if command=='M',command='L';elseif command=='m',command='l';end
    end
    if ~closed,error('WPDesign:SVG','Close SVG paths with Z before importing.');end
end
