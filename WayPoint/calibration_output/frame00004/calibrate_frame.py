import numpy as np,json
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
p=Path('calibration_output/frame00004');a=np.load(p/'data.npy');z=np.log1p(np.maximum(a,0));obs=[]
for y in range(220,741,20):
 v=np.mean(z[y-10:y+11],axis=0)
 for k in range(2,16):
  pred=107+124.6*k-.02*(y-450);xs=np.arange(round(pred)-22,round(pred)+23);vals=v[xs];w=np.maximum(vals-np.percentile(vals,25),0);strength=np.percentile(vals,90)-np.percentile(vals,25)
  if strength>.20:
   x=float(np.sum(xs*w)/sum(w));obs.append((k,y,x))
obs=np.array(obs);X=np.column_stack([np.ones(len(obs)),obs[:,0],obs[:,1]-450]);keep=np.ones(len(obs),bool)
for _ in range(5):
 c=np.linalg.lstsq(X[keep],obs[keep,2],rcond=None)[0];r=obs[:,2]-X@c;keep=np.abs(r)<4
origin,pitch,shear=c;scale=10/pitch; rms=np.sqrt(np.mean(r[keep]**2));print('fit',c,'um/px',scale,'FOV',2048*scale,'C',20480*scale,'rms',rms,'n',sum(keep))
# Independently fit upper and lower portions to assess repeatability.
for ylo,yhi in [(220,460),(480,750)]:
 q=keep&(obs[:,1]>=ylo)&(obs[:,1]<=yhi);cc=np.linalg.lstsq(X[q],obs[q,2],rcond=None)[0];print('band',ylo,'pitch',cc[1],'scale',10/cc[1])
base=Image.open(p/'display.png').convert('RGB');right=base.copy();d=ImageDraw.Draw(right);font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',30)
for k in range(16):
 col='#65ff90' if k%10==0 else '#ffd45c' if k%5==0 else '#35d9ec';y0=180;y1=820 if k%5 else 1960
 x=lambda y:origin+k*pitch+shear*(y-450)
 d.line([(x(y0),y0),(x(y1),y1)],fill=col,width=2);d.text((x(y0)-15,130),str(k*10),fill=col,font=font)
# Present at half native resolution with originals side by side.
out=Image.new('RGB',(2068,1120),(18,21,27));out.paste(base.resize((1024,1024)),(0,65));out.paste(right.resize((1024,1024)),(1044,65));d=ImageDraw.Draw(out);f=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',24);d.text((15,15),'Zoom 10 | original pixels, logarithmic contrast',font=f,fill='white');d.text((1060,15),'Tilt-fitted overlay | labels in um, relative zero',font=f,fill='white');d.text((15,1090),f'{scale:.5f} um/pixel | 10 um = {pitch:.2f} px | FOV = {2048*scale:.2f} um | tilt = {np.degrees(np.arctan(-shear)):.2f} degrees',font=f,fill='white');out.save(p/'overlay.png')
base.transform(base.size,Image.Transform.AFFINE,(1,float(shear),float(-shear*450),0,1,0),Image.Resampling.BICUBIC).save(p/'deskewed_display.png')
result=dict(zoom=10,objective='10x (user identified)',um_per_pixel=float(scale),pixels_per_10um=float(pitch),fov_width_um=float(2048*scale),inverse_zoom_coefficient_um=float(20480*scale),dx_dy=float(shear),fit_rms_px=float(rms),accepted_samples=int(sum(keep)),note='Fit visible short tick centers; relative zero. Square-pixel/Y calibration unverified. Original TIFF untouched.')
(p/'calibration.json').write_text(json.dumps(result,indent=2))
