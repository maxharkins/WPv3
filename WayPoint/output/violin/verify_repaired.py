import sys,importlib.util,json
sys.path.insert(0,'.mesh-tools')
import trimesh,numpy as np
p=r'output\violin\violin_top60_flat_repaired.stl'
m=trimesh.load_mesh(p)
assert m.is_watertight and m.is_winding_consistent
assert m.bounds[0,2]==0
spec=importlib.util.spec_from_file_location('wp_slicer',r'tools\python-slicer\slice_mesh.py');s=importlib.util.module_from_spec(spec);spec.loader.exec_module(s)
result=s.build_plan(m.vertices,m.faces,dict(spacing=2,zstep=1,fov=1000,overlap=10),status=lambda msg:print(msg,flush=True),count_only=True)
info=dict(watertight=bool(m.is_watertight),winding_consistent=bool(m.is_winding_consistent),bounds=m.bounds.tolist(),faces=len(m.faces),slicer=result)
print(json.dumps(info,indent=2))
open(r'output\violin\repaired_verification.json','w').write(json.dumps(info,indent=2))
