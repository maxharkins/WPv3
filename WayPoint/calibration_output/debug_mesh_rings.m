cd(fileparts(fileparts(mfilename('fullpath'))));addpath(genpath(pwd));
v=[0 0 0;40 0 0;40 30 0;0 30 0;0 0 10;40 0 10;40 30 10;0 30 10];
f=[1 3 2;1 4 3;5 6 7;5 7 8;1 2 6;1 6 5;2 3 7;2 7 6;3 4 8;3 8 7;4 1 5;4 5 8];
layers=sliceTriangulationToScanPaths(triangulation(f,v),struct('zStep',3,'xySpacing',2,'zPlanes',[9.9999999 7.5 5 2.5 .0000001]));
for k=1:numel(layers),fprintf('Plane %g\n',layers(k).z);disp(layers(k).contours{1});end
