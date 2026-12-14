import sys,json
sys.path.insert(0,r'.mesh-tools')
import numpy as np
import trimesh
from pathlib import Path
source=Path(r'C:\Users\SCIENTIFICA\Box\Zhang&Brown\Scan Objects\STLs\violin.stl')
m=trimesh.load_mesh(source)
lo,hi=m.bounds
cut=hi[1]-.4*(hi[1]-lo[1])

box=trimesh.creation.box(bounds=[lo-10,[hi[0]+10,cut,hi[2]+10]])
r=trimesh.boolean.intersection([m,box],engine='manifold')
r.apply_transform(np.array([[1,0,0,-lo[0]],[0,0,1,-lo[2]],[0,-1,0,cut],[0,0,0,1]],float))
r.vertices[np.abs(r.vertices[:,2])<0.001,2]=0
out=Path(r'output\violin\violin_top60_flat.stl')
r.export(out)
check=trimesh.load_mesh(out)
base=np.all(np.abs(check.triangles[:,:,2])<1e-5,axis=1)
info=dict(source_watertight=bool(m.is_watertight),output_watertight=bool(check.is_watertight),winding_consistent=bool(check.is_winding_consistent),positive_volume=bool(check.volume>0),bounds=check.bounds.tolist(),retained_thickness_fraction=float(check.extents[2]/(hi[1]-lo[1])),flat_cap_triangles=int(base.sum()),flat_cap_area=float(check.area_faces[base].sum()),faces=len(check.faces))
counts=np.bincount(check.edges_unique_inverse)
info['open_edges']=int((counts==1).sum())
assert info['open_edges']==0 and info['winding_consistent'] and info['positive_volume'] and base.sum()>0
assert abs(info['retained_thickness_fraction']-.6)<1e-6
print(json.dumps(info,indent=2))
Path(r'output\violin\verification.json').write_text(json.dumps(info,indent=2))





