from pathlib import Path
import json
import argparse
import numpy as np
from scipy.io import loadmat
from PIL import Image, ImageDraw, ImageFont

out=Path('output/violin')
cache=Path('build/scan-cache/plan-index/2ab630addc03ec205a64d208267bd23523c9dfcf953d3e4219188a710b44e2a2.mat')
r=loadmat(cache,simplify_cells=True)['result'];tiles=r['Tiles'][:2]
parser=argparse.ArgumentParser();parser.add_argument('--depth',type=float,default=.5);args=parser.parse_args()
target=r['B'][2]-args.depth*(r['B'][2]-r['A'][2])
common=np.intersect1d(tiles[0]['Z'],tiles[1]['Z']);mid=np.argmin(abs(common-target));zs=common[max(0,mid-1):mid+2]
stem='tile_1_2_overlay' if args.depth==.5 else f'tile_1_2_overlay_{args.depth*100:g}pct'
layers=[]
for ti,t in enumerate(tiles):
 for z in zs:
  i=np.argmin(abs(t['Z']-z));data=loadmat(str(t['LayerFiles'][i]),simplify_cells=True)
  seg=np.asarray(data['segments']).reshape(-1,4).reshape(-1,2,2)+np.asarray(t['XY'],float)
  layers.append((ti,float(z),seg))
seam=float(np.mean([t['XY'][1] for t in tiles]));near=np.concatenate([s.reshape(-1,2)[abs(s.reshape(-1,2)[:,1]-seam)<12] for _,_,s in layers]);cx=float(np.median(near[:,0]))
if not np.any(abs(near[:,0]-cx)<16):
 cx=float(np.median(near[near[:,0]>cx,0]))
im=Image.new('RGB',(1600,1000),'#0e1826');d=ImageDraw.Draw(im)
def font(n):return ImageFont.truetype('C:/Windows/Fonts/segoeui.ttf',n)
def text(x,y,s,n=22,c='#dae5f2'):d.text((x,y),s,font=font(n),fill=c)
colors=['#42c5ff','#ff9c50'];z0=float(np.mean(zs))
text(45,25,'Violin: tile 1 + tile 2 scanpath overlay',34)
text(45,78,f'{args.depth*100:g}% down from top | blue = tile 1 | orange = tile 2 | cached scan geometry',23)
def proj(x,y,z,cx,cy,scale,ox,oy):
 x=x-cx;y=y-cy;z=z-z0
 return (ox+scale*(.866*x-.5*y),oy+scale*(.25*x+.433*y-.866*z))
for panel in range(2):
 center=(0,-800) if panel==0 else (cx,seam);scale=.30 if panel==0 else 12
 ox,oy=(420,505) if panel==0 else (1220,505)
 for ti,z,segs in layers:
  for s in segs:
   if panel==1:
    # Clip each edge to the 32 x 32 um seam window.
    a,b=s;v=b-a;lo=0.;hi=1.
    for k in range(2):
     if abs(v[k])<1e-12:
      if abs(a[k]-center[k])>16:hi=-1;break
     else:
      q=sorted([(center[k]-16-a[k])/v[k],(center[k]+16-a[k])/v[k]]);lo=max(lo,q[0]);hi=min(hi,q[1])
    if lo>hi:continue
    s=np.array([a+lo*v,a+hi*v])
   pts=[proj(*p,z,*center,scale,ox,oy) for p in s]
   d.line(pts,fill=colors[ti],width=1 if panel==0 else 2)
 # Equal-scale axis triad.
 origin=np.array([center[0]-20,center[1]+20,z0-5]) if panel else np.array([-650,-2000,z0])
 length=5 if panel else 300
 start=proj(*origin,*center,scale,ox,oy)
 for k,label in enumerate(['X','Y','Z']):
  end=origin.copy();end[k]+=length;p=proj(*end,*center,scale,ox,oy);d.line([start,p],fill='#dce5f0',width=2);text(p[0]+4,p[1]-10,label,18)
 text(60+panel*800,140,'Physical overlay' if panel==0 else 'Seam detail: 32 x 32 um window',26)
 text(60+panel*800,810,'Equal XYZ scale; three adjacent layers' if panel==0 else 'Equal XYZ scale; axes: 5 um each',20)
text(45,870,f'Actual Z planes: '+', '.join(f'{z:.4f}' for z in zs)+' um',23)
text(45,910,f'Layer spacing: {np.median(np.diff(common)):.6f} um | XY hatch: 0.6 um | FOV overlap: 20 um',22)
text(45,950,'Tile 1 XY = (0, 0) um; tile 2 XY = (0, -1626.2913) um. Both share the same Z grid.',20)
im.save(out/(stem+'.png'))
(out/(stem+'.json')).write_text(json.dumps(dict(depth_fraction_from_top=args.depth,target_z=float(target),z_planes=zs.tolist(),tile_xy=[np.asarray(t['XY'],float).tolist() for t in tiles],seam_xy=[cx,seam],source=str(cache)),indent=2))
print((out/(stem+'.json')).read_text())
