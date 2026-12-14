function testStageImageCalibration()
% Synthetic images and positions only. Never connects to microscope hardware.
    rng(12);im=randn(160,190);template=im(61:81,83:103);
    waypoints=wpStageCalibrationWaypoints([100 -300],20,2);
    assert(height(waypoints)==147);
    assert(isequal(waypoints.Target_um(1,:),[100 -300]));
    assert(isequal(waypoints.Target_um(end,:),[100 -300]));
    assert(nnz(strcmp(waypoints.Kind,'grid'))==50);
    early=find(strcmp(waypoints.Kind,'return'));
    late=find(strcmp(waypoints.Kind,'return-late'));
    assert(all(late==early+1));
    assert(isequal(waypoints.Target_um(early,:),waypoints.Target_um(late,:)));
    shifted=circshift(im,[7 -11]);
    [xy,score,margin]=wpTrackCalibrationFeature(shifted,template);
    assert(norm(xy-[82 78])<.15);assert(score>.99&&margin>.1);
    [x,y]=meshgrid(linspace(-1,1,5));q=[x(:),y(:)];q=[q;flipud(q)];
    center=[100 -300];radius=20;A=[-2 .2;.1 3];t=(1:50).';
    p=[200 200]+radius*q*A+t*[.02 -.03];
    s=table(center+radius*q,center+radius*q,p,t,repmat({'grid'},50,1),repmat({'none'},50,1), ...
        'VariableNames',{'Target_um','Reported_um','Feature_px','Time_s','Kind','Approach'});
    fit=wpAnalyzeStageCalibration(s,center,radius);
    assert(norm(fit.StageToImage_px_per_um-A,'fro')<1e-10);
    assert(fit.AffineCV_RMS_px<1e-9);
    s.Feature_px=p+[8*q(:,1).^3,6*q(:,2).^3];
    fit=wpAnalyzeStageCalibration(s,center,radius);
    assert(fit.CurvaturePreferred&&fit.CubicCV_RMS_px<1e-8);
    early=s(1,:);early.Target_um=center;early.Feature_px=[200 200]+51*[.02 -.03]+[2 0];
    early.Time_s=51;early.Kind={'return'};early.Approach={'-1,+0'};
    late=early;late.Time_s=52;late.Feature_px=early.Feature_px+[.02 -.03]+[.4 -.1];late.Kind={'return-late'};
    s=[s;early;late];fit=wpAnalyzeStageCalibration(s,center,radius);
    assert(height(fit.Returns)==1&&height(fit.Settling)==1);
    assert(norm(fit.Settling.ImageEquivalentMotion_um-([.42 -.13]/fit.StageToImage_px_per_um))<1e-9);
    fprintf('testStageImageCalibration passed\n');
end
