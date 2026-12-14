from pathlib import Path
import numpy as np
from scipy.io import loadmat
folder=Path('build/scan-cache/plan-index');file=max(folder.glob('*.mat'),key=lambda p:p.stat().st_mtime)
d=loadmat(file,simplify_cells=True);r=d['result'];tiles=np.atleast_1d(r['Tiles']);print('file',file);print('parameters xy,z,fov,overlap',d['source']['Parameters']);print('bounds',r['A'],r['B']);print('tile count',len(tiles),'segments',r['Segments'],'strokes',r['Strokes'],'length',r['Length_um'])
missing=0
for i,t in enumerate(tiles):
 files=np.atleast_1d(t['LayerFiles']);missing+=sum(not Path(str(x)).is_file() for x in files)
 z=np.atleast_1d(t['Z']);print('tile',i+1,'xy',t['XY'],'layers',len(z),'z range',min(z),max(z))
print('missing layer files',missing)
if len(tiles)>1:
 a,b=tiles[:2];common=np.intersect1d(a['Z'],b['Z']);z=common[np.argmin(abs(common-(r['A'][2]+r['B'][2])/2))]; rows=[]
 for t in (a,b):
  k=np.argmin(abs(t['Z']-z));s=np.asarray(loadmat(str(t['LayerFiles'][k]),simplify_cells=True)['segments']).reshape(-1,4)+np.tile(t['XY'],2);rows.append(s)
 print('common z',z,'center separation',np.array(b['XY'])-a['XY']);print('world y ranges',[(float(s[:,1].min()),float(s[:,1].max())) for s in rows]);print('world x ranges',[(float(s[:,0].min()),float(s[:,2].max())) for s in rows])
 print('common y rows',len(np.intersect1d(np.round(rows[0][:,1],7),np.round(rows[1][:,1],7))))
