import sys,json
sys.path.insert(0,'.mesh-tools')
import numpy as np,trimesh
from pathlib import Path
p=Path(r'output\violin\violin_top60_flat.stl')
m=trimesh.load_mesh(p)
counts=np.bincount(m.edges_unique_inverse)
bad_edges=np.flatnonzero(counts>2)
bad_faces=np.unique(np.where(np.isin(m.edges_unique_inverse.reshape(-1,3),bad_edges))[0])
print('bad edges',len(bad_edges),'bad faces',len(bad_faces))
# Remove only the immediate small patches around coincident contacts.
bad_vertices=np.unique(m.faces[bad_faces])
remove=np.any(np.isin(m.faces,bad_vertices),axis=1)
print('patch faces',remove.sum(),'area',m.area_faces[remove].sum())
m.update_faces(~remove);m.remove_unreferenced_vertices()
trimesh.repair.fill_holes(m,use_fan=True)
trimesh.repair.fix_normals(m,multibody=True)
print('patched',m.is_watertight,m.is_winding_consistent)
m.export(r'output\violin\violin_top60_flat_repaired.stl')
r=trimesh.load_mesh(r'output\violin\violin_top60_flat_repaired.stl')
print('reloaded',r.is_watertight,r.is_winding_consistent, 'bounds',r.bounds)
assert r.is_watertight and r.is_winding_consistent
