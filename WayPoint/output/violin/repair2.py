import sys
sys.path.insert(0,'.mesh-tools')
import trimesh,numpy as np,networkx as nx
m=trimesh.load_mesh(r'output\violin\violin_top60_flat_repaired.stl')
c=np.bincount(m.edges_unique_inverse); print(np.unique(c,return_counts=True),flush=True)
e=m.edges_unique[c!=2];print('bounds',m.vertices[e].min((0,1)),m.vertices[e].max((0,1)),flush=True)
for i in range(5):
 c=np.bincount(m.edges_unique_inverse);bad=np.flatnonzero(c>2)
 if len(bad):
  fs=np.unique(np.where(np.isin(m.edges_unique_inverse.reshape(-1,3),bad))[0]);print('remove',len(fs),flush=True); mask=np.ones(len(m.faces),bool); mask[fs]=False;m.update_faces(mask)
 trimesh.repair.fill_holes(m,use_fan=True)
 c=np.bincount(m.edges_unique_inverse);print(i,np.unique(c,return_counts=True),flush=True)
 if m.is_watertight:break
m.export(r'output\violin\violin_top60_flat_repaired.stl')
