"""Count actual filled hatch intervals and owned fields without waveform/path storage."""
import argparse,json,time
from pathlib import Path
import trimesh
from slice_mesh import build_plan

parser=argparse.ArgumentParser()
parser.add_argument('stl');parser.add_argument('--longest',type=float,required=True)
parser.add_argument('--xy',type=float,required=True);parser.add_argument('--zstep',type=float,required=True)
parser.add_argument('--fov',type=float,required=True);parser.add_argument('--output',required=True)
args=parser.parse_args();started=time.perf_counter()
mesh=trimesh.load_mesh(args.stl);mesh.apply_scale(args.longest/mesh.extents.max())
result=build_plan(mesh.vertices,mesh.faces,dict(spacing=args.xy,zstep=args.zstep,fov=args.fov,overlap=10),
                  lambda text:print(text,flush=True),count_only=True)
result.update(Input=args.stl,XY_um=args.xy,ZStep_um=args.zstep,FOV_um=args.fov,TotalIncludingImport_s=time.perf_counter()-started)
Path(args.output).write_text(json.dumps(result,indent=2),encoding='utf-8')
print(json.dumps({key:value for key,value in result.items() if key!='SegmentsPerField'},indent=2),flush=True)
