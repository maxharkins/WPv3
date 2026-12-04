function path=wpChannelRasterPath(segments)
% Visit consecutive raster lines in alternating directions.
    count=size(segments,1);
    path=zeros(2*count,2);
    path(1:2:end,:)=segments(:,1:2);
    path(2:2:end,:)=segments(:,3:4);
    even=2:2:count;
    path(2*even-1,:)=segments(even,3:4);
    path(2*even,:)=segments(even,1:2);
end
