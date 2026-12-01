function [p,initialLength]=wpOrderStageRoute(p,startXY)
% Shared open-route heuristic for polygon and raster-interval coverage.
    n=size(p,1); pool=p; p=zeros(n,2); prev=startXY;
    for i=1:n
        [~,k]=min(sum((pool-prev).^2,2));
        p(i,:)=pool(k,:); prev=p(i,:); pool(k,:)=[];
    end
    initialLength=sum(vecnorm(diff([startXY;p]),2,2));
    for pass=1:5
        changed=false;
        for i=1:n-1
            if i==1, a=startXY; else, a=p(i-1,:); end
            for j=i+1:n
                old=norm(a-p(i,:)); new=norm(a-p(j,:));
                if j<n
                    old=old+norm(p(j,:)-p(j+1,:));
                    new=new+norm(p(i,:)-p(j+1,:));
                end
                if new<old-1e-9
                    p(i:j,:)=flipud(p(i:j,:)); changed=true;
                end
            end
        end
        if ~changed, break; end
    end
end
