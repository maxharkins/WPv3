import sys
sys.path.insert(0,'.mesh-tools')
import trimesh,numpy as np
m=trimesh.load_mesh(r'output\violin\violin_top60_flat.stl')
c=np.bincount(m.edges_unique_inverse);bad=np.where(c>2)[0]
for e in bad:
 fs=np.unique(np.where(m.edges_unique_inverse.reshape(-1,3)==e)[0]);print('edge',m.vertices[m.edges_unique[e]],'faces',fs,'areas',m.area_faces[fs], 'triangles',m.triangles[fs])
print('pieces',[(len(x.faces),x.is_watertight,x.volume) for x in m.split(only_watertight=False)])
