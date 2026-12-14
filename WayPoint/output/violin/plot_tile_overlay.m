root=fileparts(fileparts(fileparts(mfilename('fullpath'))));cd(root);addpath(genpath(fullfile(root,'planning')));
s=load('build/violin-preparation/plan.mat','plan');p=s.plan;
disp(p.Tiles(1).XY);disp(p.Tiles(2).XY);
f=figure('Visible','off','Color','w','Position',[50 50 1500 850]);
colors=[0 .48 .8;.95 .38 .08];
% Pick three consecutive common physical planes near mid-depth.
common=intersect(p.Tiles(1).Z,p.Tiles(2).Z);[~,mid]=min(abs(common-mean([p.A(3),p.B(3)])));zs=common(max(1,mid-1):min(numel(common),mid+1));
for panel=1:2
 ax=subplot(1,2,panel);hold(ax,'on');
 for ti=1:2
  tile=p.Tiles(ti);
  for z=zs(:)'
   [~,zi]=min(abs(tile.Z-z));[paths,~,~,~,~,exposure]=wpChannelLayerPaths(tile,zi,true);
   for k=1:numel(paths)
    xy=paths{k}+tile.XY;xyz=[xy repmat(tile.Z(zi),size(xy,1),1)];
    plot3(ax,xyz(:,1),xyz(:,2),xyz(:,3),'Color',colors(ti,:),'LineWidth',.45);
   end
  end
 end
 xlabel('Sample X (um)');ylabel('Sample Y (um)');zlabel('Sample Z (um)');grid on;view(35,28);
 if panel==1
  axis equal;title('Tiles 1 + 2: physical coordinates, equal XYZ scale');
 else
  % Zoom to their overlap at the same real scale, revealing layer spacing.
  a=p.Tiles(1).XY;b=p.Tiles(2).XY;center=(a+b)/2;
  xlim(center(1)+[-18 18]);ylim(center(2)+[-18 18]);zlim([min(zs)-1 max(zs)+1]);daspect([1 1 1]);
  title('Seam close-up: true XYZ scale');
 end
end
sgtitle(sprintf('Cached violin scanpaths | tile 1 blue, tile 2 orange | actual layer interval %.6g um',median(diff(sort(common)))));
exportgraphics(f,'output/violin/tile_1_2_overlay.png','Resolution',170);
info=struct('Tile1XY',p.Tiles(1).XY,'Tile2XY',p.Tiles(2).XY,'ZPlanes',zs,'Config',p.Config);
fid=fopen('output/violin/tile_1_2_overlay.json','w');fprintf(fid,'%s',jsonencode(info,PrettyPrint=true));fclose(fid);close(f);
