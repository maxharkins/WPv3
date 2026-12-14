import sys
sys.path.insert(0,'.mesh-tools')
import trimesh,numpy as np
p=r'output\violin\violin_top60_flat.stl'
m=trimesh.load_mesh(p)
for h in [1e-7,1e-6,1e-5,1e-4,.001]:
 r=m.copy();r.update_faces(r.nondegenerate_faces(height=h));r.update_faces(r.unique_faces());r.remove_unreferenced_vertices();trimesh.repair.fill_holes(r)
 c=np.bincount(r.edges_unique_inverse);print(h,r.is_watertight,np.unique(c,return_counts=True))
 if r.is_watertight:
  r.export(p);break
