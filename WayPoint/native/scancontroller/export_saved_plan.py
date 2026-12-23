"""Export geometry from a MATLAB v7.3 plan without deserializing MATLAB objects.

Uses the HDF5 runtime supplied with MATLAB; no Python packages are required.
Only Tiles, IsExtrusionTemplate and numeric ScanSettings are read. Embedded
figures, hardware objects and prepared waveform copies are never loaded.
The output is explicitly a simulation job, not a calibrated hardware profile.
"""
import argparse
import ctypes as C
import json
import hashlib
import math
import os
from pathlib import Path
import tempfile


class Reference:
    def __init__(self, raw, child=None):
        self.raw, self.child_name = raw, child

    def child(self, name):
        return Reference(self.raw, name)


class HDF5:
    def __init__(self, library):
        self.directory = os.add_dll_directory(str(library.parent)) if os.name == "nt" else None
        self.h = C.CDLL(str(library))
        hid = C.c_int64
        specs = {
            "H5Fopen": ([C.c_char_p, C.c_uint, hid], hid),
            "H5Fclose": ([hid], C.c_int),
            "H5Dopen2": ([hid, C.c_char_p, hid], hid),
            "H5Dclose": ([hid], C.c_int),
            "H5Dget_space": ([hid], hid),
            "H5Dget_type": ([hid], hid),
            "H5Tget_class": ([hid], C.c_int),
            "H5Tget_size": ([hid], C.c_size_t),
            "H5Tclose": ([hid], C.c_int),
            "H5Aexists": ([hid, C.c_char_p], C.c_int),
            "H5Sget_simple_extent_ndims": ([hid], C.c_int),
            "H5Sget_simple_extent_dims": ([hid, C.POINTER(C.c_uint64), C.c_void_p], C.c_int),
            "H5Screate_simple": ([C.c_int, C.POINTER(C.c_uint64), C.c_void_p], hid),
            "H5Sselect_hyperslab": ([hid, C.c_int, C.POINTER(C.c_uint64), C.c_void_p, C.POINTER(C.c_uint64), C.c_void_p], C.c_int),
            "H5Sclose": ([hid], C.c_int),
            "H5Dread": ([hid, hid, hid, hid, hid, C.c_void_p], C.c_int),
            "H5Rdereference2": ([hid, hid, C.c_int, C.c_void_p], hid),
            "H5Oclose": ([hid], C.c_int),
        }
        for name, (args, result) in specs.items():
            function = getattr(self.h, name)
            function.argtypes, function.restype = args, result
        self.h.H5open()
        self.double = hid.in_dll(self.h, "H5T_NATIVE_DOUBLE_g").value

    @staticmethod
    def checked(value):
        if value < 0:
            raise ValueError("HDF5 read failed (unsupported or damaged saved plan)")
        return value

    def open(self, file):
        return self.checked(self.h.H5Fopen(os.fsencode(file), 0, 0))

    def dataset(self, file, path):
        return Dataset(self, file, path)


class Dataset:
    def __init__(self, api, file, path):
        self.api, self.file, self.path = api, file, path
        h, check = api.h, api.checked
        if isinstance(path, Reference):
            raw = C.create_string_buffer(path.raw)
            object_id = check(h.H5Rdereference2(file, 0, 0, raw))
            if path.child_name:
                try:
                    self.id = check(h.H5Dopen2(object_id, path.child_name.encode("utf-8"), 0))
                finally:
                    h.H5Oclose(object_id)
            else:
                self.id = object_id
        else:
            self.id = check(h.H5Dopen2(file, path.encode("utf-8"), 0))
        self.space = self.type = -1
        try:
            self.space = check(h.H5Dget_space(self.id))
            self.type = check(h.H5Dget_type(self.id))
            rank = check(h.H5Sget_simple_extent_ndims(self.space))
            if rank > 8:
                raise ValueError("Unexpected saved-plan array rank")
            dims = (C.c_uint64 * rank)()
            check(h.H5Sget_simple_extent_dims(self.space, dims, None))
            self.shape = tuple(dims)
            self.count = math.prod(self.shape)
            self.kind = check(h.H5Tget_class(self.type))
            self.empty = h.H5Aexists(self.id, b"MATLAB_empty") > 0
        except BaseException:
            self.close()
            raise

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.close()

    def close(self):
        for name, close in (("type", "H5Tclose"), ("space", "H5Sclose"), ("id", "H5Dclose")):
            if getattr(self, name, -1) >= 0:
                getattr(self.api.h, close)(getattr(self, name))
                setattr(self, name, -1)

    def numbers(self, maximum=1_000_000):
        if self.empty:
            return []
        if self.kind not in (0, 1) or self.count > maximum:
            raise ValueError(f"Unsupported numeric geometry: {self.path}")
        data = (C.c_double * self.count)()
        self.api.checked(self.api.h.H5Dread(self.id, self.api.double, 0, 0, 0, data))
        result = list(data)
        if not all(math.isfinite(x) for x in result):
            raise ValueError(f"Nonfinite geometry: {self.path}")
        return result

    def references(self):
        if self.kind != 7 or self.count > 1_000_000 or self.api.h.H5Tget_size(self.type) != 8:
            raise ValueError(f"Expected MATLAB cell/struct references: {self.path}")
        data = (C.c_ubyte * (self.count * 8))()
        self.api.checked(self.api.h.H5Dread(self.id, self.type, 0, 0, 0, data))
        result = []
        for i in range(self.count):
            raw = bytes(data[i * 8 : (i + 1) * 8])
            if not any(raw):
                raise ValueError("Missing MATLAB object reference")
            result.append(Reference(raw))
        return result

    def slice(self, starts, counts):
        if self.kind not in (0, 1) or len(starts) != len(self.shape):
            raise ValueError("Expected a numeric path or mask")
        rank = len(starts)
        origin = (C.c_uint64 * rank)(*starts)
        extent = (C.c_uint64 * rank)(*counts)
        h = self.api.h
        self.api.checked(h.H5Sselect_hyperslab(self.space, 0, origin, None, extent, None))
        memory = self.api.checked(h.H5Screate_simple(rank, extent, None))
        try:
            data = (C.c_double * math.prod(counts))()
            self.api.checked(h.H5Dread(self.id, self.api.double, memory, self.space, 0, data))
            if not all(math.isfinite(x) for x in data):
                raise ValueError("Nonfinite path/mask")
            return data
        finally:
            h.H5Sclose(memory)


def export(source, target, library):
    if target.exists():
        raise ValueError(f"Output already exists: {target}")
    api = HDF5(library)
    file = api.open(source)
    root = "/WPRepresentativePlan"

    def numbers(path):
        with api.dataset(file, path) as d:
            return d.numbers()

    def refs(path):
        with api.dataset(file, path) as d:
            return d.references()

    def scalar(path):
        result = numbers(path)
        if len(result) != 1:
            raise ValueError(f"Expected scalar: {path}")
        return result[0]

    temporary = None
    try:
        if scalar(root + "/IsExtrusionTemplate") != 0:
            raise ValueError("Slice must expand the extrusion before export")
        settings = root + "/Execution/ScanSettings/"
        spacing = scalar(settings + "scan_hatch_spacing_um")
        speed = scalar(settings + "scan_speed_mm_s")
        power = scalar(settings + "power_pct")
        if not spacing > 0 or not speed > 0 or not 0 <= power <= 100:
            raise ValueError("Invalid scan settings")
        rate = speed * 1000 / spacing
        if not math.isfinite(rate) or rate > 1e7:
            raise ValueError("Unsupported sample rate")
        fields = {key: refs(root + "/Tiles/" + key) for key in ("XY", "Z", "PathsXY_um", "PathInfo")}
        tiles = len(fields["XY"])
        if not tiles or any(len(x) != tiles for x in fields.values()):
            raise ValueError("Inconsistent tile fields")
        layers = edges = exposed = 0
        tile_report = []
        fd, name = tempfile.mkstemp(prefix=target.name + ".", suffix=".partial", dir=target.parent)
        temporary = Path(name)
        with os.fdopen(fd, "w", encoding="ascii", newline="\n") as out:
            out.write(f"WP_SCAN_JOB 1\nSETTINGS simulation {rate:.17g} {spacing:.17g} 0 {max(1, math.ceil(.002*rate))}\n")
            for tile in range(tiles):
                xy = numbers(fields["XY"][tile])
                z = numbers(fields["Z"][tile])
                paths = refs(fields["PathsXY_um"][tile])
                info = refs(fields["PathInfo"][tile])
                if len(xy) != 2 or not z or len(paths) != len(z) or len(info) != len(z):
                    raise ValueError("Inconsistent tile layers")
                tile_report.append(dict(tile=tile+1, xyUm=xy, layers=len(z), firstZUm=z[0], lastZUm=z[-1]))
                for k, depth in enumerate(z):
                    with api.dataset(file, paths[k]) as path, api.dataset(file, info[k].child("LaserOn")) as mask:
                        if len(path.shape) != 2 or path.shape[0] != 2 or path.shape[1] < 2 or mask.count != path.shape[1] - 1 or min(mask.shape) != 1:
                            raise ValueError("Each Nx2 path needs exactly N-1 explicit beam states")
                        n = path.shape[1]
                        start = path.slice([0, 0], [2, 1])
                        out.write(f"LAYER {tile+1} {k+1} {xy[0]:.17g} {xy[1]:.17g} {depth:.17g} {start[0]:.17g} {start[1]:.17g}\n")
                        for first in range(0, n - 1, 4096):
                            count = min(4096, n - 1 - first)
                            points = path.slice([0, first + 1], [2, count])
                            bits = mask.slice([0, first] if mask.shape[0] == 1 else [first, 0], [1, count] if mask.shape[0] == 1 else [count, 1])
                            for j, bit in enumerate(bits):
                                if bit not in (0, 1):
                                    raise ValueError("Ambiguous beam mask")
                                out.write(f"EDGE {points[j]:.17g} {points[count+j]:.17g} {int(bit)}\n")
                                exposed += int(bit)
                            edges += count
                        out.write("END_LAYER\n")
                        layers += 1
            if not layers:
                raise ValueError("Empty plan")
            out.write("END_JOB\n")
            out.flush()
            os.fsync(out.fileno())
        # Same-directory atomic publication. Never publish an incomplete job.
        os.rename(temporary, target)
        temporary = None
        with source.open("rb") as saved:
            source_digest = hashlib.file_digest(saved, "sha256").hexdigest()
        with target.open("rb") as saved:
            job_digest = hashlib.file_digest(saved, "sha256").hexdigest()
        return dict(source=source.name, sourceSha256=source_digest, job=target.name,
                    jobSha256=job_digest, tiles=tiles, layers=layers, tileOrder=tile_report,
                    edges=edges, enabledEdges=exposed, sampleRateHz=rate, spacingUm=spacing,
                    sourcePowerPercent=power, mode="simulation", beamLeadSamples=0,
                    note="Geometry comparison input; hardware calibration and beam timing are not exported.")
    finally:
        api.h.H5Fclose(file)
        if temporary is not None:
            temporary.unlink(missing_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("target", type=Path)
    parser.add_argument("--hdf5", type=Path, default=Path(r"C:\Program Files\MATLAB\R2024a\bin\win64\hdf5.dll"))
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    report = json.dumps(export(args.source.resolve(), args.target.resolve(), args.hdf5.resolve()), indent=2)
    if args.report:
        with args.report.open("x", encoding="utf-8") as out:
            out.write(report + "\n")
    print(report)
