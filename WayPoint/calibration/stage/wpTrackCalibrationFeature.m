function [xy,score,margin] = wpTrackCalibrationFeature(image,template)
% Locate a unique template; coordinates are template-center pixels [column row].
% Requires Image Processing Toolbox. Full-template matches only.
    image=double(image);template=double(template);
    if any(size(template)>=size(image)) || std(template(:))<eps
        error('WPCal:Template','Choose a smaller feature ROI with visible contrast.');
    end
    c=normxcorr2(template,image);[h,w]=size(template);[H,W]=size(image);
    c=c(h:H,w:W);c(~isfinite(c))=-Inf;
    [score,k]=max(c(:));[r,col]=ind2sub(size(c),k);
    excluded=c;
    ry=max(2,round(h/2));rx=max(2,round(w/2));
    excluded(max(1,r-ry):min(end,r+ry),max(1,col-rx):min(end,col+rx))=-Inf;
    margin=score-max(excluded(:));
    dx=0;dy=0;
    if col>1&&col<size(c,2),dx=peak(c(r,col-1:col+1));end
    if r>1&&r<size(c,1),dy=peak(c(r-1:r+1,col));end
    xy=[col+(w-1)/2+dx,r+(h-1)/2+dy];
end
function d=peak(v)
    den=v(1)-2*v(2)+v(3);d=0;
    if isfinite(den)&&den<0,d=.5*(v(1)-v(3))/den;d=max(-.5,min(.5,d));end
end
