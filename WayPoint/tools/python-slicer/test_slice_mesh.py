import tempfile
import unittest
from pathlib import Path

import numpy as np
import shapely
import trimesh
from scipy.io import loadmat, savemat

from slice_mesh import build_plan, cross_section, raster_segments, connect_rows,check_plan_limits,split_tiles


class GeometryTests(unittest.TestCase):
    def test_tile_boundary_assignment_roundoff(self):
        region=shapely.box(0,0,1,1)
        rows=np.array([[0,-1e-13,1,-1e-13],[0,.5,1,.5]])
        ordered,paths,sizes=connect_rows(rows,region)
        self.assertEqual(len(ordered),2)
        self.assertEqual(len(paths),1)
        self.assertEqual(int(sizes.sum()),2)
        with self.assertRaisesRegex(ValueError,'could not be assigned'):
            connect_rows(np.array([[0,-1e-4,1,-1e-4]]),region)
        # A covered midpoint cannot excuse an interval crossing a real gap.
        islands=shapely.union_all([shapely.box(0,0,1,1),shapely.box(2,0,3,1)])
        with self.assertRaisesRegex(ValueError,'could not be assigned'):
            connect_rows(np.array([[-1e-6,-1e-13,1,-1e-13]]),islands)

    def setUp(self):
        self.cfg = dict(spacing=2., zstep=3., fov=60., overlap=5.)

    @staticmethod
    def box(lo, hi):
        mesh = trimesh.creation.box(extents=np.subtract(hi, lo))
        mesh.apply_translation((np.asarray(lo)+hi)/2)
        return mesh

    def test_box_and_mat_roundtrip(self):
        mesh = self.box([0, 0, 0], [40, 30, 10])
        result = build_plan(mesh.vertices, mesh.faces, self.cfg)
        self.assertEqual(result['Statistics']['planes'], 5)
        self.assertEqual(result['Segments'], 75)
        self.assertEqual(result['Strokes'], 5)
        counts=build_plan(mesh.vertices,mesh.faces,self.cfg,count_only=True)
        self.assertEqual(counts['Fields'],result['Tiles'].size)
        self.assertEqual(counts['Segments'],result['Segments'])
        with tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parents[2]/'build') as folder:
            file = Path(folder)/'result.mat'
            savemat(file, result)
            restored = loadmat(file, simplify_cells=True)
            self.assertEqual(restored['Tiles']['Segments'][0].shape, (15, 4))

    def test_closed_cavity_no_exposed_crossing(self):
        outer = self.box([0, 0, 0], [40, 30, 10])
        inner = self.box([10, 8, 2], [30, 22, 8])
        mesh = trimesh.util.concatenate([outer, inner])
        result = build_plan(mesh.vertices, mesh.faces, self.cfg)
        tile = result['Tiles'][0, 0]
        cavity = shapely.box(10+1e-6, 8+1e-6, 30-1e-6, 22-1e-6)
        for z, paths in zip(tile['Z'].ravel(), tile['StrokePaths'].ravel()):
            if not 2 < z < 8:
                continue
            for path in paths.ravel():
                world = path+tile['XY']
                self.assertTrue(shapely.intersection(shapely.LineString(world), cavity).is_empty)

    def test_notch_paths_and_coverage(self):
        polygon = shapely.Polygon([(0,0),(120,0),(100,100),(70,100),(70,60),(50,60),(50,100),(20,100)])
        segments = raster_segments(polygon, .5)
        ys=np.unique(segments[:,1])
        endpoints=np.empty((len(ys),2,2));endpoints[:,0,0]=-1;endpoints[:,1,0]=121
        endpoints[:,:,1]=ys[:,None]
        reference=shapely.intersection(polygon,shapely.linestrings(endpoints))
        actual=shapely.linestrings(segments.reshape(-1,2,2))
        delta=shapely.symmetric_difference(shapely.union_all(reference),shapely.union_all(actual))
        self.assertLess(shapely.length(delta),1e-7)
        _, paths, sizes = connect_rows(segments, polygon)
        self.assertEqual(int(sizes.sum()), len(segments))
        for path in paths:
            self.assertTrue(shapely.covers(shapely.buffer(polygon, 1e-7), shapely.LineString(path)))

    def test_tiling_and_stage_coordinates(self):
        mesh = self.box([5964, -22511, -30], [6084, -22481, -20])
        result = build_plan(mesh.vertices, mesh.faces, self.cfg)
        self.assertGreater(result['Tiles'].size, 1)
        lengths = 0.
        for tile in result['Tiles'].ravel():
            for segments in tile['Segments'].ravel():
                self.assertTrue(np.all(np.abs(segments) <= self.cfg['fov']/2+1e-7))
                lengths += (segments[:, 2]-segments[:, 0]).sum()
        self.assertGreater(lengths, 120*15*5)

    def test_full_fields_repeat_configured_overlap_in_both_axes(self):
        region=shapely.box(0,0,110,110)
        rows=np.array([[0.,y,110.,y] for y in (20.,53.,57.,90.)])
        parts=split_tiles(rows,region,60.,10.,np.array([[0.,0.],[110.,110.]]))
        self.assertEqual(len(parts),4)
        by_center={tuple(xy): local+np.tile(xy,2) for xy,local,_ in parts}
        self.assertEqual(sorted(set(x for x,y in by_center)),[30.,80.])
        self.assertEqual(sorted(set(y for x,y in by_center)),[30.,80.])
        for y in (53.,57.):
            for cy in (30.,80.):
                left=by_center[(30.,cy)];right=by_center[(80.,cy)]
                self.assertTrue(np.any(np.all(np.isclose(left,[0,y,60,y]),axis=1)))
                self.assertTrue(np.any(np.all(np.isclose(right,[50,y,110,y]),axis=1)))
        # At zero overlap the two fields meet at one edge without repeating area.
        parts=split_tiles(np.array([[0.,25.,120.,25.]]),shapely.box(0,0,120,50),60.,0.,np.array([[0.,0.],[120.,50.]]))
        world=[local+np.tile(xy,2) for xy,local,_ in parts]
        self.assertAlmostEqual(sum(np.sum(s[:,2]-s[:,0]) for s in world),120.)

    def test_field_size_controls_tiling_above_one_millimeter(self):
        mesh = self.box([0, 0, 0], [1100, 20, 2])
        cfg = dict(spacing=5., zstep=2., fov=1646.3, overlap=10.)
        wide = build_plan(mesh.vertices, mesh.faces, cfg)
        self.assertEqual(wide['Tiles'].size, 1)
        tile = wide['Tiles'][0, 0]
        for segments in tile['Segments'].ravel():
            self.assertTrue(np.all(np.abs(segments) <= cfg['fov']/2+1e-7))
        cfg['fov'] = 900.
        narrow = build_plan(mesh.vertices, mesh.faces, cfg)
        self.assertEqual(narrow['Tiles'].size, 2)

    def test_sloped_mesh_keeps_fixed_xy_field(self):
        mesh=self.box([0,0,0],[40,30,10])
        vertices=mesh.vertices.copy();vertices[:,0]+=vertices[:,2]*.2
        result=build_plan(vertices,mesh.faces,self.cfg)
        self.assertEqual(result['Tiles'].size,1)
        self.assertEqual(result['Tiles'][0,0]['Z'].size,5)

    def test_open_mesh_rejected(self):
        mesh = self.box([0,0,0], [10,10,10])
        with self.assertRaisesRegex(ValueError, 'closed manifold'):
            build_plan(mesh.vertices, mesh.faces[:-1], self.cfg)

    def test_plan_limit_reports_actual_category_and_counts(self):
        with self.assertRaisesRegex(ValueError,'1,000,001 hatch intervals.*45 unique XY fields'):
            check_plan_limits(45,1_000_001,500,1776)
        with self.assertRaisesRegex(ValueError,'1,001 unique fields'):
            check_plan_limits(1001,30000,10,20)
        check_plan_limits(45,18_226_790,1776,1776,disk_backed=True)

    def test_disk_plan_stores_only_metadata_and_deduplicates_layers(self):
        mesh=self.box([0,0,0],[40,30,10])
        with tempfile.TemporaryDirectory(dir=Path(__file__).resolve().parents[2]/'build') as folder:
            result=build_plan(mesh.vertices,mesh.faces,self.cfg,disk_directory=folder)
            tile=result['Tiles'][0,0]
            self.assertNotIn('StrokePaths',tile.dtype.names)
            self.assertEqual(result['Statistics']['unique_strokes'],1)
            self.assertEqual(result['Statistics']['stored_layers'],1)
            self.assertEqual(result['Strokes'],5)
            self.assertEqual(len(list(Path(folder).glob('*.mat'))),1)
            layer=loadmat(tile['LayerFiles'][0,0],simplify_cells=True)
            self.assertEqual(layer['segments'].shape,(15,4))

    def test_crossing_rings_and_reported_line_cleanup(self):
        ring=np.array([[0,0],[2,2],[0,2],[2,0],[0,0]],float)
        lines=np.stack((ring[:-1],ring[1:]),axis=1)
        repairs=[];region=cross_section(lines,1e-8,repairs)
        self.assertAlmostEqual(region.area,2.)
        self.assertTrue(region.is_valid);self.assertTrue(repairs)

    def test_two_curved_islands_are_exactly_two_strokes(self):
        outer=shapely.buffer(shapely.Point(0,0),40,quad_segs=64)
        inner=shapely.buffer(shapely.Point(5,0),35,quad_segs=64)
        left=shapely.intersection(shapely.difference(outer,inner),shapely.box(-50,-35,0,35))
        right=shapely.affinity.scale(left,xfact=-1,yfact=.73,origin=(0,0))
        right=shapely.affinity.translate(right,150,7.3)
        for offset in ((0,0),(6000,-20000)):
            polygon=shapely.affinity.translate(shapely.union_all([left,right]),*offset)
            for spacing in (.5,2.,4.):
                segments=raster_segments(polygon,spacing)
                ordered,paths,counts=connect_rows(segments,polygon)
                self.assertEqual(len(paths),2,'Continuous islands were fragmented')
                self.assertEqual(int(counts.sum()),len(segments))
                self.assertGreater(sum(len(path) for path in paths),2*len(segments),
                                   'Concave turns must follow boundary vertices, not shortcut outside')
                self.assertTrue(np.array_equal(np.sort(ordered,axis=0),np.sort(segments,axis=0)))
                for path in paths:
                    self.assertTrue(shapely.covers(shapely.buffer(polygon,2e-7),shapely.LineString(path)))


if __name__ == '__main__':
    unittest.main()
