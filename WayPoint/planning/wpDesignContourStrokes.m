function [paths,counts]=wpDesignContourStrokes(segments,maxLength)
% Join only shared endpoints. Never connect distinct boundaries or gaps.
    paths={};counts=[];n=size(segments,1);used=false(n,1);
    endpoints=containers.Map('KeyType','char','ValueType','any');
    for i=1:n
        for e=1:2
            p=segments(i,(1:2)+(e-1)*2);key=pointKey(p);
            if isKey(endpoints,key),endpoints(key)=[endpoints(key) i];else,endpoints(key)=i;end
        end
    end
    open=false(n,2);
    for i=1:n
        for e=1:2,open(i,e)=isscalar(endpoints(pointKey(segments(i,(1:2)+(e-1)*2))));end
    end
    % Open contours start at an end, so an arbitrary first edge cannot split
    % an otherwise continuous chain into two separate scans.
    order=[find(any(open,2)).' find(~any(open,2)).'];
    for first=order
        if used(first),continue;end
        path=[segments(first,1:2);segments(first,3:4)];used(first)=true;count=1;distance=norm(diff(path));
        if open(first,2),path=flipud(path);end
        while true
            key=pointKey(path(end,:));candidates=endpoints(key);next=0;
            for i=candidates
                if used(i),continue;end
                edge=segments(i,:);
                if norm(edge(1:2)-path(end,:))<1e-7
                    q=edge(3:4);
                elseif norm(edge(3:4)-path(end,:))<1e-7
                    q=edge(1:2);
                else
                    continue;
                end
                if distance+norm(q-path(end,:))<=maxLength
                    next=i;break;
                end
            end
            if next==0,break;end
            distance=distance+norm(q-path(end,:));path(end+1,:)=q; %#ok<AGROW>
            used(next)=true;count=count+1;
        end
        paths{end+1}=path;counts(end+1)=count; %#ok<AGROW>
    end
end
function key=pointKey(p),key=sprintf('%.0f,%.0f',round(p/1e-7));end
