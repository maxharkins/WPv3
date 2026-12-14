import sys,json
sys.path.insert(0,'.mesh-tools')
import trimesh,numpy as np,pymeshfix
m=trimesh.load_mesh(r'output\violin\violin_top60_flat.stl')
v,f=pymeshfix.clean_from_arrays(np.asarray(m.vertices),np.asarray(m.faces,dtype=np.int32),verbose=True,joincomp=False,remove_smallest_components=False)
r=trimesh.Trimesh(v,f,process=True)
print('repair result',r.is_watertight,r.is_winding_consistent,flush=True)
r.vertices[np.abs(r.vertices[:,2])<1e-5,2]=0
p=r'output\violin\violin_top60_flat_repaired.stl'
r.export(p);c=trimesh.load_mesh(p)
print('export reload',c.is_watertight,c.is_winding_consistent,'faces',len(c.faces),'bounds',c.bounds,flush=True)
assert c.is_watertight and c.is_winding_consistent
