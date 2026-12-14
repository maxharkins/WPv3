import sys
sys.path.insert(0,'.mesh-tools')
import trimesh,numpy as np
m=trimesh.load_mesh(r'output\violin\violin_top60_flat.stl')
c=np.bincount(m.edges_unique_inverse); e=m.edges_unique[c!=2]
print('bad edges',len(e),'counts',np.unique(c,return_counts=True),'ranges',m.vertices[e].min((0,1)),m.vertices[e].max((0,1)))
print('components',[(len(x.faces),x.is_watertight) for x in m.split(only_watertight=False)])
for d in [5,4,3]:
 r=m.copy(); r.merge_vertices(digits_vertex=d); r.update_faces(r.nondegenerate_faces());r.update_faces(r.unique_faces());r.remove_unreferenced_vertices();print(d,r.is_watertight,len(r.faces))
 if r.is_watertight:r.export(r'output\violin\violin_top60_flat.stl');break
