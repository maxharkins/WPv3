"""Read-only overlap diagnostics for stage-positioned saved mosaic tiles."""
import json
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw

root = Path(__file__).resolve().parents[1]
file = root / 'build/hardware-trace-20261124-034648/raw/design-mosaic-20261124-035519-974-capture_00001.tif'
im = Image.open(file)
tiles, meta = [], []
for i in range(im.n_frames):
    im.seek(i)
    tiles.append(np.asarray(im, dtype=float))
    meta.append(json.loads(str(im.tag_v2[270]).split('CustomMetadataJSON:')[1].strip('\x00\n')))
xy = np.array([m['xyz_um'][:2] for m in meta])
fov = np.array(meta[0]['fov_um'])

def orient(a, swap, sx, sy):
    if swap:
        a = a.T
    if sx < 0:
        a = a[:, ::-1]
    if sy < 0:
        a = a[::-1, :]
    return a

def filtered(a):
    a = np.log1p(np.maximum(a, 0))
    # Suppress broad illumination variation while retaining physical features.
    fy = np.fft.fftfreq(a.shape[0])[:, None]
    fx = np.fft.fftfreq(a.shape[1])[None, :]
    return np.fft.ifft2(np.fft.fft2(a) * (1-np.exp(-250*(fx*fx+fy*fy)))).real

small = [np.array(Image.fromarray(a.astype('float32')).resize((192,192),Image.Resampling.BOX)) for a in tiles]
pairs = [(i,j) for i in range(6) for j in range(i+1,6)
         if (abs(xy[i,0]-xy[j,0])<2 or abs(xy[i,1]-xy[j,1])<2)
         and np.linalg.norm(xy[i]-xy[j])<500]
results = []
for swap in [False, True]:
    for sx in [1,-1]:
        for sy in [1,-1]:
            data = [filtered(orient(a,swap,sx,sy)) for a in small]
            for scale in np.linspace(.65,1.4,76):
                scores=[]
                for i,j in pairs:
                    dx,dy = np.rint((xy[j]-xy[i])/fov*192/scale).astype(int)
                    x0,x1=max(0,dx),min(192,192+dx)
                    y0,y1=max(0,dy),min(192,192+dy)
                    if min(x1-x0,y1-y0)<24:
                        continue
                    a=data[i][y0:y1,x0:x1].ravel(); b=data[j][y0-dy:y1-dy,x0-dx:x1-dx].ravel()
                    a=a-a.mean();b=b-b.mean()
                    scores.append(float(a@b/(np.linalg.norm(a)*np.linalg.norm(b)+1e-12)))
                if len(scores)==len(pairs):
                    results.append(dict(swap=swap,sx=sx,sy=sy,scale=float(scale),score=float(np.mean(scores)),pairs=scores))
results.sort(key=lambda r:r['score'],reverse=True)
print('XY:',xy.tolist(),'FOV:',fov.tolist(),'pairs:',pairs)
for swap in [False,True]:
    for sx in [1,-1]:
        for sy in [1,-1]:
            print(next(r for r in results if (r['swap'],r['sx'],r['sy'])==(swap,sx,sy)))
(root/'build/mosaic-orientation-scores.json').write_text(json.dumps(results[:20],indent=2))

def render(swap,sx,sy,scale,name):
    data=[orient(a,swap,sx,sy) for a in small]
    lo=xy.min(0)-fov*scale/2
    size=np.ceil((xy.max(0)-xy.min(0)+fov*scale)/fov/scale*192).astype(int)
    canvas=np.zeros((size[1],size[0]));weights=np.zeros_like(canvas)
    for a,p in zip(data,xy):
        x,y=np.rint((p-fov*scale/2-lo)/fov/scale*192).astype(int)
        canvas[y:y+192,x:x+192]+=a;weights[y:y+192,x:x+192]+=1
    canvas/=np.maximum(weights,1)
    v=np.log1p(np.maximum(canvas,0));v=(v-np.percentile(v,1))/(np.percentile(v,99.5)-np.percentile(v,1))
    out=Image.fromarray((np.clip(v[::-1],0,1)*255).astype('uint8')).convert('RGB')
    label=Image.new('RGB',(out.width,out.height+24),'white');label.paste(out,(0,24));ImageDraw.Draw(label).text((5,5),name,fill='black')
    return label

best=results[0]
views=[render(False,1,1,1,'Current mapping'),render(best['swap'],best['sx'],best['sy'],best['scale'],str(best))]
out=Image.new('RGB',(sum(v.width for v in views),max(v.height for v in views)),(40,40,40))
x=0
for v in views:out.paste(v,(x,0));x+=v.width
out.save(root/'build/mosaic-orientation-comparison.png')

def corr(a,b):
    shape=(384,384)
    def c(x,y):return np.fft.ifft2(np.fft.fft2(x,shape)*np.conj(np.fft.fft2(y,shape))).real
    one=np.ones_like(a);n=np.maximum(c(one,one),1)
    sa,sb=c(a,one),c(one,b)
    varA=np.maximum(c(a*a,one)-sa*sa/n,0)
    varB=np.maximum(c(one,b*b)-sb*sb/n,0)
    return (c(a,b)-sa*sb/n)/np.sqrt(np.maximum(varA*varB,1e-12))

data=[filtered(orient(a,best['swap'],best['sx'],best['sy'])) for a in small]
observations=[]
for i,j in pairs:
    expected=(xy[j]-xy[i])/fov*192/best['scale']
    nc=corr(data[i],data[j])
    candidates=[]
    for dy in range(int(round(expected[1]))-16,int(round(expected[1]))+17):
        for dx in range(int(round(expected[0]))-16,int(round(expected[0]))+17):
            if abs(dx)>=168 or abs(dy)>=168:continue
            candidates.append((nc[dy%384,dx%384],dx,dy))
    score,dx,dy=max(candidates)
    # Parabolic subpixel estimate around the normalized-correlation peak.
    def refine(axis):
        vals=[nc[(dy+(d if axis==1 else 0))%384,(dx+(d if axis==0 else 0))%384] for d in [-1,0,1]]
        den=vals[0]-2*vals[1]+vals[2]
        return .5*(vals[0]-vals[2])/den if abs(den)>1e-9 else 0
    pixel=np.array([dx+refine(0),dy+refine(1)])
    observations.append(dict(i=i,j=j,score=float(score),stage=(xy[j]-xy[i]).tolist(),pixels=pixel.tolist()))
print('PAIR REGISTRATION:',json.dumps(observations))
D=np.array([o['stage'] for o in observations]);P=np.array([o['pixels'] for o in observations]);weights=np.array([max(o['score'],0)**2 for o in observations])
A=np.linalg.lstsq(D*weights[:,None],P*weights[:,None],rcond=None)[0]
pixel_to_stage=np.diag([1,-1])@np.linalg.inv(A)*(192/512)
residual=P-D@A
fit=dict(zoom=1.3,image_size_px=[512,512],pixel_to_stage_um_per_px=pixel_to_stage.tolist(),
         stage_to_oriented_pixels_per_um=A.tolist(),residual_px=residual.tolist(),pairs=observations,
         source_tiff=str(file),rms_small_image_px=float(np.sqrt(np.mean(residual**2))))
(root/'build/mosaic-registration-fit.json').write_text(json.dumps(fit,indent=2))
print('FIT:',json.dumps(fit))

import itertools
fitted_fov=np.abs(np.diag(pixel_to_stage))*512
scores={}
def pair_score(a,b,delta):
    dx,dy=np.rint(np.array(delta)/fitted_fov*192).astype(int)
    key=(a,b,dx,dy)
    if key not in scores:
        x0,x1=max(0,dx),min(192,192+dx);y0,y1=max(0,dy),min(192,192+dy)
        u=data[a][y0:y1,x0:x1].ravel();v=data[b][y0-dy:y1-dy,x0-dx:x1-dx].ravel()
        u=u-u.mean();v=v-v.mean();scores[key]=float(u@v/(np.linalg.norm(u)*np.linalg.norm(v)+1e-12))
    return scores[key]
permutations=[]
for permutation in itertools.permutations(range(6)):
    score=np.mean([pair_score(permutation[i],permutation[j],xy[j]-xy[i]) for i,j in pairs])
    permutations.append((float(score),permutation))
permutations.sort(reverse=True)
print('BEST PERMUTATIONS:',permutations[:5])
views=[render(False,1,1,1,'Current: raw Y direction, nominal 777 um field'),
       render(False,1,-1,fitted_fov/fov,'Corrected: Y flip, measured 631 x 627 um field')]
out=Image.new('RGB',(sum(v.width for v in views),max(v.height for v in views)),(40,40,40));x=0
for v in views:out.paste(v,(x,0));x+=v.width
out.save(root/'build/mosaic-orientation-corrected.png')
