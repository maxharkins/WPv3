"""Offline geometry worker. No instrument APIs, serial ports or hardware calls."""
from __future__ import annotations

import argparse
import hashlib
import json
import time
from pathlib import Path

import numpy as np
import shapely
import shapely.affinity
import trimesh
from scipy.io import loadmat, savemat
from scipy.spatial import cKDTree
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components


def cell(values):
    result = np.empty((1, len(values)), dtype=object)
    for i, value in enumerate(values):
        result[0, i] = value
    return result


def cross_section(lines, tolerance, repaired=None, repair_limit=0.):
    """GEOS builds rings; XOR their exteriors retains nested closed cavities."""
    if len(lines) == 0:
        return shapely.Polygon()
    # Cluster near-identical endpoints rather than rounding them independently:
    # points either side of a rounding boundary must still close the same ring.
    points=lines.reshape(-1, 2)
    pairs=cKDTree(points).query_pairs(tolerance, output_type='ndarray')
    if len(pairs):
        graph=coo_matrix((np.ones(len(pairs)), (pairs[:, 0],pairs[:, 1])), shape=(len(points),len(points)))
        _,labels=connected_components(graph, directed=False)
        representatives=np.full(labels.max()+1,len(points),dtype=int)
        np.minimum.at(representatives,labels,np.arange(len(points)))
        lines=points[representatives[labels]].reshape(-1,2,2)
    edges = shapely.linestrings(lines)
    polygons, cuts, dangles, invalid = shapely.polygonize_full(edges)
    leftover = sum(shapely.length(g) for g in (cuts, dangles, invalid))
    if leftover > tolerance * 10:
        # GEOS nodes crossing edges once. Select the resulting planar faces
        # by even/odd parity against the original segments, preserving holes
        # and overlaps without relying on self-intersecting ring traversal.
        noded=shapely.node(shapely.multilinestrings(lines))
        polygons,cuts,dangles,invalid=shapely.polygonize_full(shapely.get_parts(noded))
        leftover=sum(shapely.length(g) for g in (cuts,dangles,invalid))
        if leftover>max(tolerance*10,repair_limit):
            raise ValueError(f"Unclosed slice edges ({leftover:g} um); repair mesh")
        selected=[]
        if leftover>tolerance*10:
            # Only zero-area fragments totalling <=10% of the requested XY/Z
            # sampling may be removed; report their length for review.
            cleaned=shapely.difference(noded,shapely.union_all([cuts,dangles,invalid]))
            coords,group=shapely.get_coordinates(shapely.get_parts(cleaned),return_index=True)
            keep=group[:-1]==group[1:]
            a=coords[:-1][keep];b=coords[1:][keep]
        else:
            a=lines[:,0];b=lines[:,1]
        for polygon in shapely.get_parts(polygons):
            point=shapely.get_coordinates(shapely.point_on_surface(polygon))[0]
            active=(a[:,1]>point[1])!=(b[:,1]>point[1])
            xs=a[active,0]+(point[1]-a[active,1])*(b[active,0]-a[active,0])/(b[active,1]-a[active,1])
            if np.count_nonzero(xs>point[0])%2:
                selected.append(polygon)
        if repaired is not None:
            repaired.append({'dangling_um':leftover})
        return shapely.union_all(selected)
    else:
        shells = [shapely.Polygon(p.exterior) for p in shapely.get_parts(polygons)]
    if not shells:
        return shapely.Polygon()
    region = shells[0]
    for shell in shells[1:]:
        region = shapely.symmetric_difference(region, shell)
    if not shapely.is_valid(region):
        raise ValueError("Invalid slice polygon; repair mesh")
    return region


def raster_segments(region, spacing):
    result = []
    row_count = 0
    for piece in shapely.get_parts(region):
        if piece.geom_type != "Polygon" or piece.is_empty:
            continue
        x0, y0, x1, y1 = piece.bounds
        count = max(1, int(np.ceil((y1 - y0) / spacing)))
        row_count += count
        if row_count > 1_000_000:
            raise ValueError("Slice exceeds one million raster rows")
        ys = y0 + (np.arange(count) + .5) * ((y1 - y0) / count)
        endpoints = np.empty((count, 2, 2))
        endpoints[:, 0, 0] = x0 - 1
        endpoints[:, 1, 0] = x1 + 1
        endpoints[:, :, 1] = ys[:, None]
        # One GEOS overlay for the entire hatch set, so polygon indexing and
        # noding aren't repeated for every individual raster row.
        clipped = shapely.intersection(piece, shapely.multilinestrings(endpoints))
        parts = shapely.get_parts(shapely.get_parts(clipped))
        parts = parts[shapely.get_type_id(parts) == 1]  # LineString; ignore point touches.
        parts = parts[shapely.length(parts) > 1e-8]
        if len(parts):
            a = shapely.get_coordinates(shapely.get_point(parts, 0))
            b = shapely.get_coordinates(shapely.get_point(parts, -1))
            result.append(np.column_stack((np.minimum(a[:, 0], b[:, 0]), a[:, 1],
                                           np.maximum(a[:, 0], b[:, 0]), b[:, 1])))
    return np.concatenate(result) if result else np.empty((0, 4))


def connect_rows(segments, region):
    """Raster each connected island independently, retaining curved turns."""
    pieces=shapely.get_parts(region)
    midpoint=shapely.points((segments[:,0]+segments[:,2])/2,segments[:,1])
    assigned=np.zeros(len(segments),dtype=bool)
    ordered,paths,sizes=[],[],[]
    for piece in pieces:
        if piece.geom_type!='Polygon':
            continue
        keep=shapely.covers(piece,midpoint)&~assigned
        # Clipping and translating a tile independently can put a boundary
        # row a few floating-point ulps outside the translated polygon.
        # Admit only intervals whose ENTIRE line is within the existing
        # 1e-7 um numerical tolerance, not just a nearby midpoint.
        pending=np.flatnonzero(~assigned&~keep)
        if len(pending):
            near=pending[shapely.distance(piece,midpoint[pending])<=1e-7]
            if len(near):
                lines=shapely.linestrings(segments[near].reshape(-1,2,2))
                keep[near]=shapely.covers(shapely.buffer(piece,1e-7,quad_segs=1),lines)
        if not np.any(keep):
            continue
        assigned|=keep
        local,local_paths,local_sizes=connect_island(segments[keep],piece)
        ordered.append(local);paths.extend(local_paths);sizes.extend(local_sizes.ravel())
    if not np.all(assigned):
        raise ValueError('Raster interval could not be assigned to its filled island')
    return np.concatenate(ordered),paths,np.asarray(sizes,dtype=float)[None,:]


def boundary_arc(coords, distances, start, end, a, b):
    """Forward arc on a closed ring; include every intervening STL vertex."""
    first=np.searchsorted(distances,start,side='right')
    last=np.searchsorted(distances,end,side='left')
    if start<=end:
        between=coords[first:last]
    else:
        between=np.concatenate((coords[first:],coords[1:last]))
    return np.vstack((a,between,b))


def connect_island(segments, region):
    """Match neighboring rows, routing non-straight turns on their boundary."""
    segments = segments[np.lexsort((segments[:, 0], segments[:, 1]))]
    _, starts, counts = np.unique(segments[:, 1], return_index=True, return_counts=True)
    row = np.repeat(np.arange(len(starts)), counts)
    endpoints = segments.reshape(-1, 2, 2).copy()
    endpoints[row % 2 == 1] = endpoints[row % 2 == 1, ::-1]
    successor = np.full(len(segments), -1, dtype=np.int64)
    sources=[];targets=[]
    for r in range(len(starts)-1):
        a=np.arange(starts[r],starts[r]+counts[r])
        b=np.arange(starts[r+1],starts[r+1]+counts[r+1])
        if counts[r]==counts[r+1]:
            sources.append(a);targets.append(b)
        else:
            sources.append(np.repeat(a,len(b)));targets.append(np.tile(b,len(a)))
    source=np.concatenate(sources) if sources else np.empty(0,int)
    target=np.concatenate(targets) if targets else np.empty(0,int)
    routes={}
    predecessor = np.zeros(len(segments), dtype=bool)
    if len(source):
        connectors = np.stack((endpoints[source, 1], endpoints[target, 0]), axis=1)
        # Match WayPoint's 1e-7 um boundary tolerance; exact floating-point
        # covers otherwise fragments turns lying on a slanted boundary.
        connector_region=shapely.buffer(region,1e-7,quad_segs=1)
        shapely.prepare(connector_region)
        allowed = shapely.covers(connector_region, shapely.linestrings(connectors))
        # Exact coincident endpoints need no connector geometry.
        allowed |= np.all(connectors[:, 0] == connectors[:, 1], axis=1)
        cost=np.linalg.norm(connectors[:,1]-connectors[:,0],axis=1)
        curved={}
        bad=np.flatnonzero(~allowed)
        if len(bad):
            # Linear-reference both endpoints on the same boundary ring.
            # Only arcs confined to this row strip are eligible: no route
            # may detour around a hole, skip rows, or visit a different island.
            for ring in [region.exterior,*region.interiors]:
                coords=np.asarray(ring.coords)
                cumulative=np.r_[0.,np.cumsum(np.linalg.norm(np.diff(coords,axis=0),axis=1))]
                line=shapely.LineString(coords)
                begin=shapely.points(connectors[bad,0]);end=shapely.points(connectors[bad,1])
                near=(shapely.distance(line,begin)<=1e-7)&(shapely.distance(line,end)<=1e-7)
                indices=bad[near]
                if not len(indices):
                    continue
                da=shapely.line_locate_point(line,shapely.points(connectors[indices,0]))
                db=shapely.line_locate_point(line,shapely.points(connectors[indices,1]))
                for k,start,end in zip(indices,da,db):
                    a,b=connectors[k]
                    candidates=[boundary_arc(coords,cumulative,start,end,a,b),
                                boundary_arc(coords,cumulative,end,start,b,a)[::-1]]
                    best=None;best_length=np.inf
                    y0=min(a[1],b[1])-1e-7;y1=max(a[1],b[1])+1e-7
                    for arc in candidates:
                        if np.any(arc[:,1]<y0) or np.any(arc[:,1]>y1):
                            continue
                        length=np.linalg.norm(np.diff(arc,axis=0),axis=1).sum()
                        if length<best_length and shapely.covers(connector_region,shapely.LineString(arc)):
                            best=arc;best_length=length
                    if best is not None:
                        curved[k]=best;allowed[k]=True;cost[k]=best_length
        # One successor and predecessor per interval; branches start another
        # stroke only where an actual split/merge requires it.
        for k in np.argsort(cost):
            s,t=source[k],target[k]
            if allowed[k] and successor[s]<0 and not predecessor[t]:
                successor[s]=t;predecessor[t]=True
                if k in curved:
                    routes[s]=curved[k]
    paths, sizes = [], []
    for seed in np.flatnonzero(~predecessor):
        chunks=[endpoints[seed]];current=seed;size=1
        while current >= 0:
            next_row=successor[current]
            if next_row<0:
                break
            if current in routes:
                chunks.append(routes[current][1:-1])
            chunks.append(endpoints[next_row]);current=next_row;size+=1
        paths.append(np.concatenate(chunks));sizes.append(size)
    return segments, paths, np.asarray(sizes, dtype=float)[None, :]


def split_tiles(segments, region, fov, overlap, bounds=None, geometry=True):
    span = fov
    if span <= 0 or not 0 <= overlap < span:
        raise ValueError("Invalid field size or tile overlap")
    pitch = span - overlap
    if bounds is None:
        bounds = np.asarray(region.bounds).reshape(2, 2)
    count = 1 + np.ceil(np.maximum(0, bounds[1] - bounds[0] - span) / pitch).astype(int)
    if np.any(count > 1000):
        raise ValueError("More than 1000 tiles along one axis")
    first_center = bounds.mean(axis=0) - (count - 1) * pitch / 2
    # Clip against each entire field independently; shared strips are scanned twice.
    pieces = []
    for ix in range(count[0]):
        left = first_center[0] + ix * pitch - span / 2
        right = left + span
        a = np.maximum(segments[:, 0], left)
        b = np.minimum(segments[:, 2], right)
        keep = b - a > 1e-8
        if not np.any(keep):
            continue
        rows = np.column_stack((a[keep], segments[keep, 1], b[keep], segments[keep, 3]))
        for j in range(count[1]):
            xy = first_center + np.array([ix, j]) * pitch
            in_field = (rows[:, 1] >= xy[1] - span / 2 - 1e-9) & (rows[:, 1] <= xy[1] + span / 2 + 1e-9)
            if overlap == 0 and j < count[1] - 1:
                in_field &= rows[:, 1] < xy[1] + span / 2 - 1e-9
            if not np.any(in_field):
                continue
            local = rows[in_field] - np.tile(xy, 2)
            if np.any(np.abs(local) > fov / 2 + 1e-7):
                raise ValueError("Raster exceeds calibrated field")
            if not geometry:
                owned_region=None
            elif np.prod(count)==1:
                owned_region=region
            else:
                field_lo=xy-span/2
                field_hi=xy+span/2
                owned_region=shapely.intersection(region,shapely.box(*field_lo,*field_hi))
            pieces.append((xy, local,owned_region))
    return pieces


def build_plan(vertices, faces, cfg, status=lambda _: None, count_only=False, disk_directory=None):
    started = time.perf_counter()
    if disk_directory is not None:
        disk_directory=Path(disk_directory);disk_directory.mkdir(parents=True,exist_ok=True)
    unique_strokes=set();stored_layers={};unique_samples=0
    vertices = np.asarray(vertices, dtype=float)
    faces = np.asarray(faces, dtype=np.int64)
    if vertices.ndim != 2 or vertices.shape[1] != 3 or not np.all(np.isfinite(vertices)):
        raise ValueError("Invalid mesh vertices")
    if faces.ndim != 2 or faces.shape[1] != 3 or np.any(faces < 0) or np.any(faces >= len(vertices)):
        raise ValueError("Invalid triangle indices")
    spacing, zstep = float(cfg['spacing']), float(cfg['zstep'])
    if not np.isfinite(spacing) or spacing <= 0 or not np.isfinite(zstep) or zstep <= 0:
        raise ValueError("Spacing and Z step must be positive")
    lo, hi = vertices.min(axis=0), vertices.max(axis=0)
    center = (lo + hi) / 2
    mesh = trimesh.Trimesh(vertices=vertices-center, faces=faces, process=False)
    if not mesh.is_watertight:
        raise ValueError("Filled-volume slicing requires a closed manifold STL")
    height = hi[2] - lo[2]
    if height <= 1e-8:
        raise ValueError("Mesh has no Z thickness")
    count = int(np.ceil(height / zstep)) + 1
    if count > 2000:
        raise ValueError("Volume plan exceeds 2000 Z planes")
    zs = np.linspace(hi[2], lo[2], count)
    epsilon = min(height / 4, max(height * 1e-8, 1e-7))
    probes = np.clip(zs, lo[2]+epsilon, hi[2]-epsilon)-center[2]
    tolerance = max(1e-8, np.max(hi-lo)*1e-10)
    stats = {'validation_s': time.perf_counter()-started, 'planes': count,
             'triangles': len(faces), 'polygon_s': 0., 'raster_paths_s': 0.,
             'raster_clip_s':0.,'row_connection_s':0.,'length_count_s':0.}
    status(f"Intersecting {len(faces):,} triangles at {count} Z planes")
    t = time.perf_counter()
    # Restrict Trimesh to active triangle Z intervals instead of scanning every
    # triangle for every plane. Vertex heights are the cached normal dots.
    triangle_z=mesh.vertices[mesh.faces,2]
    low=triangle_z.min(axis=1);high=triangle_z.max(axis=1)
    low_order=np.argsort(low);high_order=np.argsort(high)
    sorted_low=low[low_order];sorted_high=high[high_order]
    active=np.zeros(len(faces),dtype=bool);add=drop=0
    sections=[None]*count
    for zi in np.argsort(probes):
        z=probes[zi]
        stop=np.searchsorted(sorted_low,z+1e-8,side='right')
        active[low_order[add:stop]]=True;add=stop
        stop=np.searchsorted(sorted_high,z-1e-8,side='left')
        active[high_order[drop:stop]]=False;drop=stop
        ids=np.flatnonzero(active)
        sections[zi]=trimesh.intersections.mesh_plane(mesh,[0,0,1],[0,0,z],local_faces=ids,
                         cached_dots=mesh.vertices[:,2]-z)[:,:,:2]
    stats['mesh_sections_s'] = time.perf_counter()-t
    tiles = {}
    total, length_um, strokes = 0, 0., 0
    repaired_z=[];probe_offsets=[];dangling_lengths=[]
    for zi, edges in enumerate(sections):
        if zi % 10 == 0:
            status(f"Raster/toolpaths: plane {zi+1}/{count}; {strokes:,} strokes, {len(unique_strokes):,} distinct geometries")
        if len(edges) == 0:
            continue
        # XY remains in the centered mesh frame for robust GEOS operations.
        t = time.perf_counter()
        repairs=[]
        try:
            region = cross_section(edges, tolerance, repairs, min(spacing,zstep)*.1)
        except ValueError as original:
            if 'Unclosed slice edges' not in str(original):
                raise
            # A plane through almost-coplanar STL vertices can create tiny
            # dangling edges. Probe immediately beside that plane instead of
            # dropping edges. Every offset is recorded and limited to 0.1%
            # of the smaller requested sampling step.
            allowed=min(spacing,zstep)*.001
            for delta in (-1e-6,1e-6,-1e-5,1e-5,-1e-4,1e-4):
                if abs(delta)>allowed:
                    continue
                z=probes[zi]+delta
                if not lo[2]-center[2]<z<hi[2]-center[2]:
                    continue
                ids=np.flatnonzero((low<=z+1e-8)&(high>=z-1e-8))
                retry=trimesh.intersections.mesh_plane(mesh,[0,0,1],[0,0,z],local_faces=ids,
                               cached_dots=mesh.vertices[:,2]-z)[:,:,:2]
                try:
                    region=cross_section(retry,tolerance,repairs,min(spacing,zstep)*.1)
                    probe_offsets.append((zs[zi],delta));repairs.append(True)
                    break
                except ValueError:
                    pass
            else:
                raise original
        if repairs:
            repaired_z.append(zs[zi])
            dangling_lengths.append(max((r.get('dangling_um',0.) for r in repairs if isinstance(r,dict)),default=0.))
        stats['polygon_s'] += time.perf_counter()-t
        if region.is_empty or region.area <= 0:
            continue
        t = time.perf_counter()
        segments = raster_segments(region, spacing)
        stats['raster_clip_s']+=time.perf_counter()-t
        mesh_xy_bounds=np.stack((lo[:2]-center[:2],hi[:2]-center[:2]))
        for xy, local,owned_region in split_tiles(segments, region, cfg['fov'], cfg['overlap'],mesh_xy_bounds,not count_only):
            global_xy=xy+center[:2];key=tuple(np.round(global_xy,8))
            if count_only:
                tile=tiles.setdefault(key,{'layers':0,'segments':0})
                tile['layers']+=1;tile['segments']+=len(local);total+=len(local)
                continue
            local_region = shapely.affinity.translate(owned_region, -xy[0], -xy[1])
            connect_started=time.perf_counter()
            local, paths, sizes = connect_rows(local, local_region)
            stats['row_connection_s']+=time.perf_counter()-connect_started
            global_xy = xy + center[:2]
            key = tuple(np.round(global_xy, 8))
            if disk_directory is None:
                tile = tiles.setdefault(key, {'XY': global_xy[None, :], 'Z': [], 'Segments': [], 'StrokePaths': [], 'StrokeEdges': []})
            else:
                tile=tiles.setdefault(key,{'XY':global_xy[None,:],'Z':[],'LayerFiles':[],
                      'LayerLength_um':[],'LayerSegmentCounts':[],'LayerStrokeCounts':[]})
            tile['Z'].append(zs[zi])
            path_keys=[hashlib.sha256(np.asarray(p,dtype='<f8').tobytes()).hexdigest() for p in paths]
            total += len(local);strokes += len(paths)
            count_started=time.perf_counter()
            path_lengths=[np.linalg.norm(np.diff(path, axis=0), axis=1).sum() for path in paths]
            layer_length=sum(path_lengths)
            for path_key,path_length in zip(path_keys,path_lengths):
                if path_key not in unique_strokes:
                    unique_strokes.add(path_key);unique_samples+=max(2,int(np.ceil(path_length/spacing)))
            length_um+=layer_length
            if disk_directory is None:
                tile['Segments'].append(local);tile['StrokePaths'].append(cell(paths));tile['StrokeEdges'].append(sizes)
            else:
                identity=hashlib.sha256(local.astype('<f8').tobytes()+''.join(path_keys).encode()).hexdigest()
                layer_file=disk_directory/(identity+'.mat')
                if identity not in stored_layers:
                    savemat(str(layer_file),{'segments':local,'paths':cell(paths),'counts':sizes,
                            'pathKeys':cell(path_keys),'length_um':layer_length},do_compression=False)
                    stored_layers[identity]=True
                tile['LayerFiles'].append(str(layer_file.resolve()))
                tile['LayerLength_um'].append(layer_length);tile['LayerSegmentCounts'].append(len(local));tile['LayerStrokeCounts'].append(len(paths))
            stats['length_count_s']+=time.perf_counter()-count_started
            check_plan_limits(len(tiles),total,zi+1,count,disk_directory is not None)
        stats['raster_paths_s'] += time.perf_counter()-t
    if not tiles:
        raise ValueError("Mesh produced no filled cross sections")
    if count_only:
        return {'Fields':len(tiles),'Segments':total,'FieldLayers':sum(t['layers'] for t in tiles.values()),
                'Planes':count,'Dimensions_um':(hi-lo).tolist(),
                'SegmentsPerField':[{ 'xy_um':list(key),**value } for key,value in tiles.items()],
                'Seconds':time.perf_counter()-started}
    fields=('XY','Z','Segments','StrokePaths','StrokeEdges') if disk_directory is None else ('XY','Z','LayerFiles','LayerLength_um','LayerSegmentCounts','LayerStrokeCounts')
    records = np.empty((1, len(tiles)), dtype=[(key, object) for key in fields])
    for i, tile in enumerate(tiles.values()):
        for key, value in tile.items():
            records[0, i][key] = (np.asarray(value)[None, :] if key in ('Z','LayerLength_um','LayerSegmentCounts','LayerStrokeCounts') else cell(value) if key in ('Segments','StrokePaths','StrokeEdges','LayerFiles') else value)
    stats['compute_s'] = time.perf_counter()-started
    stats['fields']=len(tiles)
    stats['unique_strokes']=len(unique_strokes);stats['stored_layers']=len(stored_layers)
    stats['unique_exposure_samples']=unique_samples
    stats['disk_backed']=disk_directory is not None
    stats['repaired_planes']=len(repaired_z)
    stats['offset_probe_planes']=len(probe_offsets)
    stats['max_removed_dangling_um']=max(dangling_lengths,default=0.)
    return {'Tiles': records, 'Segments': total, 'Strokes': strokes, 'Length_um': length_um,
            'A': lo[None, :], 'B': hi[None, :], 'Statistics': stats,
            'RepairedSliceZ_um':np.asarray(repaired_z)[None,:],
            'ProbeOffsets_um':np.asarray(probe_offsets).reshape(-1,2)}


def check_plan_limits(fields,segments,plane,planes,disk_backed=False):
    if fields>1000:
        raise ValueError(f"XY field limit reached: {fields:,} unique fields (limit 1,000), "
                         f"{segments:,} raster intervals; processed Z plane {plane}/{planes}.")
    if segments>1_000_000 and not disk_backed:
        raise ValueError(f"Raster interval limit reached: {segments:,} hatch intervals (limit 1,000,000), "
                         f"{fields:,} unique XY fields; processed Z plane {plane}/{planes}. "
                         "Hatch intervals are not stage moves. Plan size limit prevents excessive preloaded waveform memory.")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--input', required=True)
    parser.add_argument('--output', required=True)
    parser.add_argument('--status', required=True)
    parser.add_argument('--cache-dir')
    args = parser.parse_args()
    status_file = Path(args.status)
    def status(message):
        status_file.write_text(message, encoding='utf-8')
    try:
        request = loadmat(args.input, simplify_cells=True)
        cfg = {key: float(request[key]) for key in ('spacing','zstep','fov','overlap')}
        result = build_plan(request['vertices'], request['faces']-1, cfg, status,disk_directory=args.cache_dir)
        status('Writing completed toolpaths')
        savemat(args.output, result, do_compression=False, long_field_names=True)
        status('Completed')
    except Exception as exc:
        status(f'ERROR: {exc}')
        raise


if __name__ == '__main__':
    main()
