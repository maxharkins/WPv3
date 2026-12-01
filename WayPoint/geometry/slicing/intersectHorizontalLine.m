function xInts = intersectHorizontalLine(poly, y)
% Half-open edge crossings, in the same edge order as the scalar algorithm.
% Horizontal edges are excluded, and shared vertices are counted once.
    xInts=[];
    a=poly(1:end-1,:); b=poly(2:end,:);
    hit=(a(:,2)<=y & b(:,2)>y) | (b(:,2)<=y & a(:,2)>y);
    if ~any(hit), return; end
    a=a(hit,:); b=b(hit,:);
    t=(y-a(:,2))./(b(:,2)-a(:,2));
    xInts=(a(:,1)+t.*(b(:,1)-a(:,1))).';
end
