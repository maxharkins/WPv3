import numpy as np,json
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
p=Path('calibration_output/frame00005');z=np.log1p(np.maximum(np.load(p/'data.npy'),0));obs=[]
for y in range(1170,1981,40):
 v=np.median(z[y-20:y+21],axis=0)
 for k in range(4):
  pred=417+489*k-.02*(y-1500);xs=np.arange(round(pred)-75,round(pred)+76);val=v[xs];w=np.maximum(val-np.percentile(val,20),0);strength=np.percentile(val,85)-np.percentile(val,20)
  if strength>.12:obs.append((k,y,float(np.sum(xs*w)/sum(w))))
obs=np.array(obs);X=np.column_stack([np.ones(len(obs)),obs[:,0],obs[:,1]-1500]);keep=np.ones(len(obs),bool)
for _ in range(5):
 c=np.linalg.lstsq(X[keep],obs[keep,2],rcond=None)[0];r=obs[:,2]-X@c;keep=np.abs(r)<18
origin,pitch,shear=c;scale=10/pitch;rms=np.sqrt(np.mean(r[keep]**2));print('fit',c,'scale',scale,'fov',2048*scale,'C',81920*scale,'rms',rms,'n',sum(keep))
for k in range(4):
 q=keep&(obs[:,0]==k);print('tick',k,'n',sum(q),'mean residual',np.mean(r[q]))
base=Image.open(p/'display.png').convert('RGB');right=base.copy();d=ImageDraw.Draw(right);f=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',32)
for k in range(4):
 pts=[(origin+k*pitch+shear*(y-1500),y) for y in [1120,2000]];d.line(pts,fill='#35d9ec',width=2);d.text((pts[0][0]-28,1060),str(k*10)+' um',font=f,fill='#35d9ec')
out=Image.new('RGB',(2068,1120),(18,21,27));out.paste(base.resize((1024,1024)),(0,65));out.paste(right.resize((1024,1024)),(1044,65));d=ImageDraw.Draw(out);f=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',23);d.text((15,15),'Zoom 40 | logarithmic contrast',font=f,fill='white');d.text((1060,15),'Fitted band centers | assuming 10 um intervals',font=f,fill='white');d.text((15,1090),f'{scale:.5f} um/pixel | 10 um = {pitch:.1f} px | field width = {2048*scale:.2f} um | provisional',font=f,fill='white');out.save(p/'overlay.png')
base.transform(base.size,Image.Transform.AFFINE,(1,float(shear),float(-shear*1500),0,1,0),Image.Resampling.BICUBIC).save(p/'deskewed_display.png')
(p/'calibration.json').write_text(json.dumps(dict(assumed_zoom=40,assumed_tick_interval_um=10,um_per_pixel=float(scale),pixels_per_10um=float(pitch),fov_width_um=float(2048*scale),inverse_zoom_coefficient_um=float(81920*scale),dx_dy=float(shear),fit_rms_px=float(rms),accepted_samples=int(sum(keep)),note='Provisional: broad noisy bands; 10 um interval and zoom40 with same 10x objective assumed. Source untouched. Y uncalibrated.'),indent=2))
