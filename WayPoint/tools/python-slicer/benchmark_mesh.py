"""Benchmark the actual subprocess and MAT transport used by WayPoint."""
import argparse
import json
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import trimesh
from scipy.io import loadmat, savemat

parser = argparse.ArgumentParser()
parser.add_argument('stl')
parser.add_argument('--output', required=True)
parser.add_argument('--longest', type=float, default=1200)
parser.add_argument('--xy', type=float, default=.5)
parser.add_argument('--zstep', type=float, default=2)
parser.add_argument('--fov', type=float, default=1646.291267676838/1.3)
parser.add_argument('--disk',action='store_true')
args = parser.parse_args()
folder = Path(args.output);folder.mkdir(parents=True, exist_ok=True)
started = time.perf_counter()
mesh = trimesh.load_mesh(args.stl)
mesh.apply_scale(args.longest/mesh.extents.max())
mesh.apply_translation(-mesh.bounds.mean(axis=0))
load_s = time.perf_counter()-started
request = dict(vertices=mesh.vertices, faces=mesh.faces+1, spacing=args.xy,
               zstep=args.zstep, fov=args.fov, overlap=10.)
t = time.perf_counter()
savemat(folder/'input.mat', request, do_compression=False)
save_s = time.perf_counter()-t
t = time.perf_counter()
last_status=''
(folder/'status.txt').unlink(missing_ok=True)
command=[sys.executable, str(Path(__file__).with_name('slice_mesh.py')),
                           '--input', str(folder/'input.mat'), '--output', str(folder/'output.mat'),
                           '--status', str(folder/'status.txt')]
if args.disk:
    command+=['--cache-dir',str(folder/'paths')]
process = subprocess.Popen(command)
while process.poll() is None:
    time.sleep(1)
    if (folder/'status.txt').exists():
        current=(folder/'status.txt').read_text(encoding='utf-8')
        if current!=last_status:
            print(current,flush=True);last_status=current
if process.returncode:
    raise SystemExit(process.returncode)
process_s = time.perf_counter()-t
t = time.perf_counter();result = loadmat(folder/'output.mat', simplify_cells=True)
read_s = time.perf_counter()-t
report = dict(stl=args.stl, dimensions_um=mesh.extents.tolist(), xy_um=args.xy,
              zstep_um=args.zstep, fov_um=args.fov, triangles=len(mesh.faces),
              import_scale_s=load_s, input_write_s=save_s, worker_and_output_s=process_s,
              output_read_s=read_s, round_trip_s=save_s+process_s+read_s,
              total_including_import_s=time.perf_counter()-started,
              segments=int(result['Segments']), strokes=int(result['Strokes']),
              statistics=result['Statistics'])
(folder/'benchmark.json').write_text(json.dumps(report, indent=2), encoding='utf-8')
print(json.dumps(report, indent=2), flush=True)
