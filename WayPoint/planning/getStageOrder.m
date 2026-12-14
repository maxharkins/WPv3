function [centers, order] = getStageOrder(centers, startXY)
% Order an open stage route using nearest neighbors and bounded 2-opt.
    validateattributes(centers,{'numeric'},{'2d','ncols',2,'real','finite'});
    if nargin<2,startXY=[0 0];end
    validateattributes(startXY,{'numeric'},{'vector','numel',2,'real','finite'});
    startXY=reshape(startXY,1,2);pool=1:size(centers,1);order=zeros(size(pool));previous=startXY;
    for i=1:numel(order)
        [~,k]=min(sum((centers(pool,:)-previous).^2,2));
        order(i)=pool(k);previous=centers(pool(k),:);pool(k)=[];
    end
    centers=centers(order,:);n=size(centers,1);
    for pass=1:5
        changed=false;
        for i=1:n-1
            if i==1,a=startXY;else,a=centers(i-1,:);end
            for j=i+1:n
                old=norm(a-centers(i,:));new=norm(a-centers(j,:));
                if j<n
                    old=old+norm(centers(j,:)-centers(j+1,:));
                    new=new+norm(centers(i,:)-centers(j+1,:));
                end
                if new<old-1e-9
                    centers(i:j,:)=flipud(centers(i:j,:));order(i:j)=order(j:-1:i);changed=true;
                end
            end
        end
        if ~changed,break;end
    end
end
