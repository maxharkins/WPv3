function [path,speeds,exposure]=wpContinuousStroke(paths,normalSpeed,travelSpeed)
% Concatenate exposed paths with beam-on connecting edges in one buffer.
    path=zeros(0,2);speeds=zeros(0,1);
    exposure=false(0,1);
    for k=1:numel(paths)
        p=paths{k};
        if isempty(p),continue;end
        if ~isempty(path)
            if norm(path(end,:)-p(end,:))<norm(path(end,:)-p(1,:)),p=flipud(p);end
            speeds(end+1,1)=travelSpeed;
            exposure(end+1,1)=false;
        end
        path=[path;p]; %#ok<AGROW>
        speeds=[speeds;repmat(normalSpeed,size(p,1)-1,1)]; %#ok<AGROW>
        exposure=[exposure;true(size(p,1)-1,1)]; %#ok<AGROW>
    end
end
