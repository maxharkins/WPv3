cd(fileparts(fileparts(mfilename('fullpath'))));addpath(genpath(pwd));
t=stlread('C:\Users\SCIENTIFICA\Box\Zhang&Brown\Scan Objects\STLs\violin.stl');
v=layFlatGeometry(t.Points);v=v*(1200/max(max(t.Points)-min(t.Points)));
v=wpPlaceDesignMesh(v,[0 0],'max',0);lo=min(v);hi=max(v);disp([lo;hi]);
height=hi(3)-lo(3);zs=linspace(hi(3),lo(3),ceil(height/2)+1);
epsilon=min(height/4,max(height*1e-8,1e-7));
layers=sliceTriangulationToScanPaths(triangulation(t.ConnectivityList,v),struct('xySpacing',2,'zPlanes',min(hi(3)-epsilon,max(lo(3)+epsilon,zs))));
tol=max(1e-6,max(hi-lo)*1e-8);
warning('error','MATLAB:polyshape:repairedBySimplify');repairedCount=0;
for zi=1:numel(layers)
 for k=1:numel(layers(zi).contours)
  xy=layers(zi).contours{k};
  xy=xy([true;vecnorm(diff(xy),2,2)>tol],:);
  if size(xy,1)>1&&norm(xy(1,:)-xy(end,:))<=tol,xy(end,:)=[];end
  while size(xy,1)>3
   before=xy-xy([end 1:end-1],:);after=xy([2:end 1],:)-xy;
   cr=before(:,1).*after(:,2)-before(:,2).*after(:,1);
   redundant=abs(cr)<=tol*(vecnorm(before,2,2)+vecnorm(after,2,2)) & sum(before.*after,2)>=0;
   if ~any(redundant),break;end
   xy(redundant,:)=[];
  end
  if size(xy,1)<3,continue;end
  try,[p,repaired]=wpMeshSlicePolygon(xy);repairedCount=repairedCount+repaired;
  catch ME
   save('calibration_output/violin_bad_ring.mat','xy','zi','k','tol','layers','v');
   fprintf('Failed plane %d z=%g ring=%d points=%d: %s\n',zi,zs(zi),k,size(xy,1),ME.identifier);rethrow(ME);
  end
 end
end
fprintf('PASS: %d violin planes; %d rings repaired without repeated MATLAB warnings\n',numel(layers),repairedCount);
