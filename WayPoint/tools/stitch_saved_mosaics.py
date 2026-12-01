"""Export calibrated, stage-positioned mosaics without modifying acquisitions."""
import json
import re
import warnings
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'build/stitched-mosaics'
OUT.mkdir(exist_ok=True)
warnings.filterwarnings('ignore', category=UserWarning)
groups = {}
issues = []
for path in sorted((ROOT / 'build').rglob('*.tif')):
    if any(s in str(path) for s in ['callback-lifetime', 'designer-lifetime', 'fixed-z-simulation', 'stitched-mosaics']):
        continue
    key = str(path.parent.parent.relative_to(ROOT / 'build')) + '/' + re.sub(r'_\d+(?:_\d+)?$', '', path.stem)
    try:
        im = Image.open(path)
        page = 0
        while True:
            try:
                im.seek(page)
                data = np.asarray(im).astype(np.float32)
                description = str(im.tag_v2.get(270, ''))
                if 'CustomMetadataJSON:' in description:
                    md = json.loads(description.split('CustomMetadataJSON:')[1].rstrip('\x00\n\r '))
                elif '053308-153' in path.name:
                    events = [json.loads(line) for line in (path.parent.parent/'checkpoints.jsonl').read_text().splitlines()]
                    snapshots = {e['data']['volume']: e['data']['xyz'] for e in events if e['event']=='position_snapshot_prepared' and e['time']>'2026-11-24 05:33:00'}
                    if page == 0:
                        # Preserve the unpositioned first plane separately, without inventing XY.
                        Image.fromarray(data).save(OUT/'incomplete-acquisition-unpositioned-first-plane.tif')
                        issues.append(dict(file=str(path.relative_to(ROOT)),page=0,error='No measured XY for first plane; exported separately'))
                        page += 1
                        continue
                    md = dict(xyz_um=snapshots[page+1],zoom_factor=1.3,position_source='diagnostic position_snapshot_prepared')
                else:
                    raise ValueError('No custom position metadata')
                xyz = np.array(md['xyz_um'], float)
                zoom = float(md['zoom_factor'])
                if not np.all(np.isfinite(xyz)) or zoom <= 0:
                    raise ValueError('Invalid position or zoom')
                groups.setdefault(key, []).append((data, xyz, 820.10716804 / zoom, str(path.relative_to(ROOT)), page, md))
                page += 1
            except EOFError:
                break
            except Exception as exc:
                issues.append(dict(file=str(path.relative_to(ROOT)), page=page, error=str(exc)))
                break
    except Exception as exc:
        issues.append(dict(file=str(path.relative_to(ROOT)), error=str(exc)))

records = []
for number, (key, frames) in enumerate(groups.items(), 1):
    # Maximum projection at each measured XY, retaining all saved depth planes.
    tiles = {}
    for data, xyz, fov, path, page, md in frames:
        position = (round(xyz[0], 3), round(xyz[1], 3), fov, data.shape)
        if position in tiles:
            tiles[position] = np.maximum(tiles[position], data)
        else:
            tiles[position] = data.copy()
    positions = list(tiles)
    pixel_um = min(p[2] / p[3][1] for p in positions)
    lo = np.min([[p[0]-p[2]/2, p[1]-p[2]/2] for p in positions], axis=0)
    hi = np.max([[p[0]+p[2]/2, p[1]+p[2]/2] for p in positions], axis=0)
    # Limit overview exports to practical dimensions while preserving physical scale.
    pixel_um = max(pixel_um, max(hi-lo)/5000)
    width, height = np.ceil((hi-lo)/pixel_um).astype(int)+2
    total = np.zeros((height, width), np.float32)
    weight = np.zeros_like(total)
    for p, data in tiles.items():
        n = max(1, round(p[2]/pixel_um))
        data = np.asarray(Image.fromarray(data).resize((n,n), Image.Resampling.BILINEAR))
        # Increasing source rows point toward negative stage Y. Canvas rows do too.
        x = round((p[0]-p[2]/2-lo[0])/pixel_um)
        y = round((hi[1]-(p[1]+p[2]/2))/pixel_um)
        edge = np.minimum(np.arange(n)+1, np.arange(n,0,-1)).astype(np.float32)
        edge = np.minimum(edge, max(n*.12,1))
        feather = edge[:,None]*edge[None,:]
        total[y:y+n,x:x+n] += data*feather
        weight[y:y+n,x:x+n] += feather
    mask = weight > 0
    result = total / np.maximum(weight, 1e-12)
    name = f'{number:02d}-' + key.replace('/', '--').replace('\\','--')
    Image.fromarray(result).save(OUT / (name+'.tif'))
    values = result[mask]
    low, high = np.percentile(values, [1,99.8])
    gray = (np.clip((result-low)/max(high-low,1),0,1)*255).astype(np.uint8)
    gray[~mask] = 0
    preview = Image.fromarray(gray).convert('RGB')
    preview.thumbnail((1400,1100))
    label = Image.new('RGB',(max(preview.width,650),preview.height+70),'#20242b')
    label.paste(preview,(0,70))
    draw = ImageDraw.Draw(label)
    draw.text((12,8),key,fill='white')
    draw.text((12,28),f'{len(tiles)} XY tiles | {len(frames)} saved planes | FOV {frames[0][2]:.2f} um | X right, Y up',fill='white')
    draw.text((12,47),'Stage-positioned; feathered overlaps; maximum projection over saved Z; display contrast stretched',fill='white')
    label.save(OUT / (name+'.png'))
    records.append(dict(name=name,source=key,tiles=len(tiles),planes=len(frames),fov_um=frames[0][2],pixel_um=pixel_um,
        xy_bounds_um=[lo.tolist(),hi.tolist()],z_range_um=[min(f[1][2] for f in frames),max(f[1][2] for f in frames)],
        sources=sorted(set(f[3] for f in frames))))

thumbs=[]
for r in records:
    im=Image.open(OUT/(r['name']+'.png'))
    im.thumbnail((480,380))
    cell=Image.new('RGB',(500,410),'#20242b'); cell.paste(im,((500-im.width)//2,25))
    ImageDraw.Draw(cell).text((10,8),f"{r['name'][:2]} | {r['tiles']} tiles / {r['planes']} planes",fill='white')
    thumbs.append(cell)
sheet=Image.new('RGB',(1500,410*((len(thumbs)+2)//3)),'#15181e')
for i,im in enumerate(thumbs): sheet.paste(im,((i%3)*500,(i//3)*410))
sheet.save(OUT/'all-mosaics.png')
(OUT/'index.json').write_text(json.dumps(dict(calibration='FOV_um = 820.10716804 / zoom',mosaics=records,read_issues=issues),indent=2))
print(json.dumps(dict(mosaics=[dict(name=r['name'],tiles=r['tiles'],planes=r['planes']) for r in records],issues=issues),indent=2))
