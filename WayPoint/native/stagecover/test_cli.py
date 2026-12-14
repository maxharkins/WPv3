"""Independent continuous-area coverage checks for the native bin solver."""
import random
import subprocess
import sys
import tempfile
from pathlib import Path


def subtract(r, c):
    a = [max(r[0], c[0]), max(r[1], c[1])]
    b = [min(r[2], c[2]), min(r[3], c[3])]
    if b[0] <= a[0] or b[1] <= a[1]:
        return [r]
    pieces = [[r[0], r[1], a[0], r[3]], [b[0], r[1], r[2], r[3]],
              [a[0], r[1], b[0], a[1]], [a[0], b[1], b[0], r[3]]]
    return [p for p in pieces if p[2] > p[0] and p[3] > p[1]]


def solve(exe, rects, span, budget=0.05):
    with tempfile.TemporaryDirectory() as directory:
        src, dst = Path(directory)/'in.dat', Path(directory)/'out.dat'
        src.write_text(f'{span} {budget} {len(rects)}\n' +
                       ''.join(' '.join(map(str, r))+'\n' for r in rects))
        subprocess.run([exe, str(src), str(dst)], check=True, capture_output=True)
        lines = dst.read_text().splitlines()
        count, candidates, targets, elapsed = map(float, lines[0].split())
        centers = [list(map(float, line.split())) for line in lines[1:]]
        assert len(centers) == count and candidates >= count and targets > 0
        for r in rects:
            remaining = [r]
            for x, y in centers:
                box = [x-span/2, y-span/2, x+span/2, y+span/2]
                remaining = [q for p in remaining for q in subtract(p, box)]
            area = sum((p[2]-p[0])*(p[3]-p[1]) for p in remaining)
            assert area < 1e-7, (r, remaining)
        return centers


if __name__ == '__main__':
    exe = str(Path(sys.argv[1]).resolve())
    assert len(solve(exe, [[-100, -200, -90, -190]], 80)) == 1
    assert len(solve(exe, [[0, 0, 10, 10], [70, 0, 80, 10],
                           [300, 0, 310, 10], [370, 0, 380, 10]], 100)) == 2
    # Thin strips, disjoint clusters, duplicate layers and exact bin boundaries.
    solve(exe, [[0, 0, 200, 0.01], [0, 0, 200, 0.01], [10, 30, 10.01, 300]], 80)
    solve(exe, [[0, 0, 80, 80], [80, 80, 160, 160]], 80, 0)
    rng = random.Random(17)
    for trial in range(12):
        rects = []
        for _ in range(40):
            x, y = rng.uniform(-700, -100), rng.uniform(200, 700)
            rects.append([x, y, x+rng.uniform(.01, 150), y+rng.uniform(.01, 150)])
        solve(exe, rects, 80)
    print('PASS: native solver continuous coverage, sparse clusters, strips, duplicates, boundaries and randomized geometry')
