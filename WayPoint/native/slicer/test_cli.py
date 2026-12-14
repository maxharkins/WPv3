"""No third-party packages required. Tests the active NanoVDB CPU rectangle pipeline."""
import pathlib
import struct
import subprocess
import sys
import tempfile


def box(lo, hi):
    v = [(lo,lo,lo),(hi,lo,lo),(hi,hi,lo),(lo,hi,lo),
         (lo,lo,hi),(hi,lo,hi),(hi,hi,hi),(lo,hi,hi)]
    f = [(0,2,1),(0,3,2),(4,5,6),(4,6,7),(0,1,5),(0,5,4),
         (1,2,6),(1,6,5),(2,3,7),(2,7,6),(3,0,4),(3,4,7)]
    return [[v[i] for i in t] for t in f]


def write_stl(path, faces, binary):
    if binary:
        with path.open('wb') as out:
            out.write(b'solid binary fixture'.ljust(80, b'\0'))
            out.write(struct.pack('<I', len(faces)))
            for f in faces:
                out.write(struct.pack('<12fH', 0,0,0, *[p for v in f for p in v], 0))
    else:
        path.write_text('solid test\n' + ''.join(
            'facet normal 0 0 0\nouter loop\n' + ''.join(
                'vertex %s %s %s\n' % tuple(v) for v in f) + 'endloop\nendfacet\n'
            for f in faces) + 'endsolid test\n')


def read(path):
    with path.open('rb') as inp:
        assert inp.read(8) == b'WPSRECT1'
        assert struct.unpack('<II',inp.read(8)) == (1,0)
        nx,ny,nz=struct.unpack('<3Q',inp.read(24))
        origin=struct.unpack('<5d',inp.read(40))
        result=bytearray(nx*ny*nz)
        rectCount=0
        for z in range(nz):
            layer,n=struct.unpack('<2Q',inp.read(16));assert layer==z
            rectCount+=n
            for i in range(n):
                x,y,w,h=struct.unpack('<4Q',inp.read(32))
                assert w and h and x+w<=nx and y+h<=ny
                for row in range(y,y+h):
                    at=(z*ny+row)*nx+x
                    assert not any(result[at:at+w])
                    result[at:at+w]=bytes([1])*w
        assert not inp.read(1)
        return (nx,ny,nz),origin,result,rectCount


def main():
    exe = sys.argv[1]
    with tempfile.TemporaryDirectory() as temp:
        folder = pathlib.Path(temp)
        fixtures = [box(0,4), box(0,4)+box(1,3),
                    [[(0,0,0),(4,0,0),(0,4,0)],[(0,0,0),(0,0,4),(4,0,0)],
                     [(0,0,0),(0,4,0),(0,0,4)],[(4,0,0),(0,0,4),(0,4,0)]]]
        for fi, faces in enumerate(fixtures):
            expected = {}
            for binary in [False, True]:
                stl = folder / ('%d-%s.stl' % (fi,binary))
                write_stl(stl, faces, binary)
                for spacing in [0.1, 0.25]:
                    modes = ['cpu','auto']
                    for mode in modes:
                        out = stl.with_suffix('.%s.%s.wpr' % (spacing,mode))
                        args = [exe,str(stl),'--xy',str(spacing),'--z','0.5','--backend',mode,'--out',str(out)]
                        done = subprocess.run(args,capture_output=True,text=True)
                        assert done.returncode == 0, done.stderr
                        decoded = read(out)
                        dims,geom,bits,nrect = decoded
                        for z in range(dims[2]):
                            zz=geom[2]+(z+.5)*geom[4]
                            for y in range(dims[1]):
                                yy=geom[1]+(y+.5)*geom[3]
                                for x in range(dims[0]):
                                    xx=geom[0]+(x+.5)*geom[3]
                                    expectedBit = True if fi==0 else not(1<xx<3 and 1<yy<3 and 1<zz<3) if fi==1 else xx+yy+zz<4
                                    if fi==2 and abs(xx+yy+zz-4)<1e-5: continue
                                    assert bool(bits[(z*dims[1]+y)*dims[0]+x])==expectedBit,(fi,x,y,z)
                        if fi==0: assert nrect==dims[2], 'Solid layers should merge into one rectangle'

                        if spacing not in expected:
                            expected[spacing] = decoded
                        assert decoded == expected[spacing], (fi,binary,spacing,mode,'CPU/auto or STL encoding mismatch')
                        # Refuse overwrite; preserve both existing output and existing partial files.
                        old = out.read_bytes()
                        assert subprocess.run(args,capture_output=True).returncode != 0
                        assert out.read_bytes() == old
                        out.unlink()
                        partial = pathlib.Path(str(out)+'.partial');partial.write_bytes(b'preserve')
                        assert subprocess.run(args,capture_output=True).returncode != 0
                        assert partial.read_bytes() == b'preserve'
                        partial.unlink()
        # Exercise deep volumes and final empty layers.
        stl = folder/'depth.stl';write_stl(stl, box(0,4), True)
        for dz in [0.03, 0.04]:
            expected = None
            for mode in (['cpu','auto']):
                out = folder/('depth-%s-%s.wpr' % (dz,mode))
                done = subprocess.run([exe,str(stl),'--xy','0.1','--z',str(dz),'--backend',mode,'--out',str(out)],
                    capture_output=True,text=True)
                assert done.returncode == 0, done.stderr
                decoded = read(out)
                if expected is None:
                    expected = decoded
                assert decoded == expected, ('depth mismatch',dz,mode)
        for option in ['--tile','--batch','--memory-mb']:
            done=subprocess.run([exe,str(stl),'--xy','1','--z','1',option,'32','--dry-run'],capture_output=True,text=True)
            assert done.returncode != 0 and 'Unknown option' in done.stderr
        bad = folder/'invalid.stl';bad.write_text('solid truncated\nvertex 0 0 0\n')
        assert subprocess.run([exe,str(bad),'--xy','1','--z','1','--dry-run'],capture_output=True).returncode != 0
    print('CLI ASCII/binary, NanoVDB occupancy, rectangles, and overwrite protection passed')


if __name__ == '__main__':
    main()
