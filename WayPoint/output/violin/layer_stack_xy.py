from pathlib import Path
import json
import numpy as np
from scipy.io import loadmat
from PIL import Image, ImageDraw, ImageFont

out=Path('output/violin')
cache=Path('build/scan-cache/plan-index/2ab630addc03ec205a64d208267bd23523c9dfcf953d3e4219188a710b44e2a2.mat')
r=loadmat(cache,simplify_cells=True)['result']; tiles=r['Tiles'][:2]
allz=np.unique(np.concatenate([np.atleast_1d(t['Z']) for t in r['Tiles']]))
lo,hi=float(r['A'][2]),float(r['B'][2])
W=1500; rowh=200; top=145
im=Image.new('RGB',(W,top+21*rowh+65),'#101a28'); d=ImageDraw.Draw(im)
font=lambda n: ImageFont.truetype('C:/Windows/Fonts/segoeui.ttf',n)
def label(x,y,s,n=23,c='#dce7f3'):d.text((x,y),s,font=font(n),fill=c)
label(40,25,'Violin scanpaths: XY slices at 5% depth intervals',34)
label(40,80,'Blue: tile 1   |   Orange: tile 2   |   Depth measured downward from top   |   All panels same XY scale',21)
colors=['#42c5ff','#ff9c50']; entries=[]
scale=.15; x_origin=850
for row,pct in enumerate(range(0,101,5)):
 target=hi-(hi-lo)*pct/100; z=float(allz[np.argmin(abs(allz-target))]); cy=top+row*rowh+rowh/2
 d.line((35,top+row*rowh,1465,top+row*rowh),fill='#334356',width=1)
 label(45,cy-37,f'{pct:>3}% down',23);label(45,cy-6,f'Z = {z:.2f} µm',19,'#9eafc4')
 present=[]
 for ti,t in enumerate(tiles):
  arr=np.atleast_1d(t['Z']); i=int(np.argmin(abs(arr-z)))
  if abs(arr[i]-z)>1e-6:continue
  present.append(ti+1)
  seg=np.asarray(loadmat(str(t['LayerFiles'][i]),simplify_cells=True)['segments']).reshape(-1,4).reshape(-1,2,2)+np.asarray(t['XY'],float)
  for a,b in seg:
   d.line([(x_origin+a[1]*scale,cy-a[0]*scale),(x_origin+b[1]*scale,cy-b[0]*scale)],fill=colors[ti],width=1)
 entries.append(dict(percent=pct,z=z,tiles_present=present))
 if not present:label(570,cy-15,'No tile 1 or 2 paths on this plane',19,'#9eafc4')
label(40,top+21*rowh+15,'XY projection; horizontal = sample Y, vertical = sample X. Rows are arranged for comparison, not Z scale.',19,'#a9b9ca')
im.save(out/'tile_1_2_xy_depth_stack.png')
(out/'tile_1_2_xy_depth_stack.json').write_text(json.dumps(entries,indent=2))
print(json.dumps(entries,indent=2))
