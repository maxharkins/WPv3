function segments=wpPolygonRasterSegments(polygon,spacing)
% Sweep active edges; half-open crossings preserve holes and vertex parity.
    validateattributes(spacing,{'numeric'},{'scalar','real','finite','positive'});
    pieces=regions(polygon);rows={};rowCount=0;
    for p=1:numel(pieces)
        boundary=wpPolygonBoundaryData(pieces(p));a=boundary.First;b=boundary.Last;
        [~,limits]=boundingbox(pieces(p));height=diff(limits);
        n=max(1,ceil(height/spacing));
        if rowCount+n>1e6,error('WPDesign:Size','Polygon fill exceeds one million raster rows.');end
        rowCount=rowCount+n;
        nonhorizontal=a(:,2)~=b(:,2);a=a(nonhorizontal,:);b=b(nonhorizontal,:);
        low=min(a(:,2),b(:,2));high=max(a(:,2),b(:,2));
        [low,order]=sort(low);high=high(order);a=a(order,:);b=b(order,:);
        slope=(b(:,1)-a(:,1))./(b(:,2)-a(:,2));
        active=zeros(0,1);next=1;result=cell(n,1);
        for r=1:n
            y=limits(1)+(r-.5)*height/n;
            stop=next;while stop<=numel(low)&&low(stop)<=y,stop=stop+1;end
            active=[active;(next:stop-1)'];next=stop; %#ok<AGROW>
            active=active(high(active)>y);
            xs=sort(a(active,1)+(y-a(active,2)).*slope(active));
            if mod(numel(xs),2),error('WPDesign:RasterParity','Unpaired polygon crossings.');end
            left=xs(1:2:end);right=xs(2:2:end);keep=right-left>1e-8;
            left=left(keep);right=right(keep);ys=repmat(y,numel(left),1);
            result{r}=[left ys right ys];
        end
        rows{end+1,1}=vertcat(result{:}); %#ok<AGROW>
    end
    segments=vertcat(zeros(0,4),rows{:});
end
