import sys
sys.path.insert(0,'.mesh-tools')
import trimesh
p=r'output\violin\violin_top60_flat_repaired.stl'
r=trimesh.load_mesh(p)
s=trimesh.load_mesh(r'output\violin\violin_top60_flat.stl')
parts=[c for c in s.split(only_watertight=False) if c.is_watertight and c.volume>1]
print('Restoring separate parts',[(len(c.faces),c.volume) for c in parts])
r=trimesh.util.concatenate([r]+parts);r.export(p)
c=trimesh.load_mesh(p);assert c.is_watertight and c.is_winding_consistent
print('Final',c.is_watertight,c.bounds)
