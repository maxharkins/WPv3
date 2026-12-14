function boundary=wpPolygonBoundaryData(polygon)
% Cache independent closed rings once, including hole boundaries.
    vertices=polygon.Vertices;
    separators=[0;find(any(isnan(vertices),2));size(vertices,1)+1];
    first=zeros(size(vertices));last=first;count=0;
    for k=1:numel(separators)-1
        indices=separators(k)+1:separators(k+1)-1;
        if numel(indices)<2,continue;end
        n=numel(indices);target=count+(1:n);
        first(target,:)=vertices(indices,:);
        last(target,:)=vertices(indices([2:end 1]),:);count=count+n;
    end
    first=first(1:count,:);last=last(1:count,:);edge=last-first;
    valid=sum(edge.^2,2)>0;
    boundary=struct('First',first(valid,:),'Last',last(valid,:), ...
        'Edge',edge(valid,:),'Vertices',vertices);
end
