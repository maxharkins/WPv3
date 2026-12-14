"""No third-party packages required. Optional --gpu requires a working GPU context."""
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
        assert inp.read(8) == b'WPSMASK1'
        assert struct.unpack('<II', inp.read(8)) == (1,0)
        nx,ny,nz,tile,batch = struct.unpack('<5Q', inp.read(40))
        origin = struct.unpack('<5d', inp.read(40))
        result, seen = bytearray(nx*ny*nz), bytearray(nx*ny*nz)
        while header := inp.read(56):
            assert len(header) == 56
            x,y,z,w,h,n,words = struct.unpack('<7Q',header)
            packed = struct.unpack('<%dI' % (words*h*n), inp.read(words*h*n*4))
            for k in range(n):
                for j in range(h):
                    for i in range(w):
                        at = ((z+k)*ny+y+j)*nx+x+i
                        assert not seen[at]
                        seen[at] = 1
                        result[at] = (packed[(k*h+j)*words+i//32] >> (i%32)) & 1
                    if w%32:
                        assert packed[(k*h+j)*words+words-1] >> (w%32) == 0
        assert all(seen)
        return (nx,ny,nz), origin, result


def main():
    exe = sys.argv[1]
    gpu = '--gpu' in sys.argv[2:]
    with tempfile.TemporaryDirectory() as temp:
        folder = pathlib.Path(temp)
        fixtures = [box(0,4), box(0,4)+box(1,3),
                    [[(0,0,0),(4,0,0),(0,4,0)],[(0,0,0),(0,0,4),(4,0,0)],
                     [(0,0,0),(0,4,0),(0,0,4)],[(4,0,0),(0,0,4),(0,4,0)]]]
        for fi, faces in enumerate(fixtures):
            expected = None
            for binary in [False, True]:
                stl = folder / ('%d-%s.stl' % (fi,binary))
                write_stl(stl, faces, binary)
                for tile in [3, 33]:
                    modes = ['cpu', 'gpu'] if gpu else ['cpu']
                    for mode in modes:
                        out = stl.with_suffix('.%d.%s.wps' % (tile,mode))
                        args = [exe,str(stl),'--xy','0.1','--z','0.5','--tile',str(tile),
                                '--batch','3','--backend',mode,'--out',str(out)]
                        done = subprocess.run(args,capture_output=True,text=True)
                        assert done.returncode == 0, done.stderr
                        decoded = read(out)
                        if expected is None:
                            expected = decoded
                        assert decoded == expected, (fi,binary,tile,mode,'CPU/GPU or tile mismatch')
                        # Refuse overwrite; preserve both existing output and existing partial files.
                        old = out.read_bytes()
                        assert subprocess.run(args,capture_output=True).returncode != 0
                        assert out.read_bytes() == old
                        out.unlink()
                        partial = pathlib.Path(str(out)+'.partial');partial.write_bytes(b'preserve')
                        assert subprocess.run(args,capture_output=True).returncode != 0
                        assert partial.read_bytes() == b'preserve'
                        partial.unlink()
        # Exercise full 64/128-layer arrays, final partial batches, and PBO reuse.
        stl = folder/'batch.stl';write_stl(stl, box(0,4), True)
        expected = None
        for batch in [64,128]:
            for mode in (['cpu','gpu'] if gpu else ['cpu']):
                out = folder/('batch-%d-%s.wps' % (batch,mode))
                done = subprocess.run([exe,str(stl),'--xy','0.1','--z','0.03',
                    '--tile','33','--batch',str(batch),'--backend',mode,'--out',str(out)],
                    capture_output=True,text=True)
                assert done.returncode == 0, done.stderr
                decoded = read(out)
                if expected is None:
                    expected = decoded
                assert decoded == expected, ('layer batch mismatch',batch,mode)
        bad = folder/'invalid.stl';bad.write_text('solid truncated\nvertex 0 0 0\n')
        assert subprocess.run([exe,str(bad),'--xy','1','--z','1','--dry-run'],capture_output=True).returncode != 0
    print('CLI ASCII/binary, packing, tiles, batches, overwrite protection' + (' and GPU equivalence' if gpu else '') + ' passed')


if __name__ == '__main__':
    main()
