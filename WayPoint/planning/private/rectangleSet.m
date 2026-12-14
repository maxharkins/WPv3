function result = rectangleSet(operation, rectangles, boxes)
% Exact axis-aligned rectangle sets: [xmin ymin xmax ymax], in microns.
    result=zeros(0,4);
    switch operation
        case 'union'
            for i=1:size(rectangles,1)
                pieces=rectangleSet('subtract',rectangles(i,:),result);
                result=[result;pieces]; %#ok<AGROW>
            end
        case 'intersect'
            for i=1:size(boxes,1)
                pieces=[max(rectangles(:,1:2),boxes(i,1:2)), ...
                    min(rectangles(:,3:4),boxes(i,3:4))];
                result=[result;pieces(all(pieces(:,3:4)>pieces(:,1:2),2),:)]; %#ok<AGROW>
            end
            result=rectangleSet('union',result,[]);
        case 'subtract'
            result=rectangles;
            for i=1:size(boxes,1)
                next=zeros(0,4);c=boxes(i,:);
                for j=1:size(result,1)
                    r=result(j,:);a=max(r(1:2),c(1:2));b=min(r(3:4),c(3:4));
                    if any(b<=a)
                        next(end+1,:)=r; %#ok<AGROW>
                    else
                        p=[r(1:2) a(1) r(4);b(1) r(2) r(3:4); ...
                            a(1) r(2) b(1) a(2);a(1) b(2) b(1) r(4)];
                        next=[next;p(all(p(:,3:4)>p(:,1:2),2),:)]; %#ok<AGROW>
                    end
                end
                result=next;
                if isempty(result),break;end
            end
        otherwise
            error('WPPlan:RectangleOperation','Unknown rectangle operation.');
    end
end
