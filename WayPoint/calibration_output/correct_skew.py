import numpy as np
from PIL import Image,ImageDraw,ImageFont
from pathlib import Path
import json
p=Path('calibration_output');a=np.load(p/'data.npy');z=np.log1p(np.maximum(a,0));obs=[]
for y in range(780,1261,8):
 if 945<y<1090:continue
 v=np.median(z[y-3:y+4],axis=0);v=v-np.convolve(v,np.ones(19)/19,'same')
 for k in range(4):
  pred=410+124.7*k-.021*(y-1100);xs=np.arange(round(pred)-4,round(pred)+5);j=np.argmax(v[xs]);x=xs[j]
  if v[x]>.18:obs.append((k,y,x))
obs=np.array(obs);X=np.column_stack([np.ones(len(obs)),obs[:,0],obs[:,1]-1100]);keep=np.ones(len(obs),bool)
for _ in range(5):
 c=np.linalg.lstsq(X[keep],obs[keep,2],rcond=None)[0];r=obs[:,2]-X@c;keep=np.abs(r)<1.8
origin,pitch,shear=c;print('refined fit',c,'rms',np.sqrt(np.mean(r[keep]**2)),sum(keep))
# Render cropped overlay with full, thin tilted centerlines for direct alignment checks.
base=Image.open(p/'log.png').convert('RGB'); crop=(390,740,850,1290);left=base.crop(crop).resize((690,825));right=left.copy();d=ImageDraw.Draw(right)
for k in range(31):
 color='#65ff90' if k%10==0 else '#ffd45c' if k%5==0 else '#35d9ec'
 y0=780 if k%10==0 else 835 if k%5==0 else 965
 y1=1255 if k%10==0 else 1190 if k%5==0 else 1070
 pts=[((origin+k*pitch/10+shear*(y-1100)-390)*1.5,(y-740)*1.5) for y in (y0,y1)]
 d.line(pts,fill=color,width=1)
 # Mark measured line center, without implying that faint endpoints were detected.
font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',21)
out=Image.new('RGB',(1400,930),(18,21,27));out.paste(left,(0,75));out.paste(right,(710,75));d=ImageDraw.Draw(out)
d.text((15,15),'Ruler crop',font=font,fill='white');d.text((725,15),'Refined tilt overlay (10 / 50 / 100 um)',font=font,fill='white');d.text((15,905),f'{100/pitch:.4f} um/pixel | tick tilt: {np.degrees(np.arctan(-shear)):.2f} degrees from vertical',font=font,fill='white');out.save(p/'overlay_corrected.png')
# Deskew only the observed stem tilt using a horizontal shear; leave y untouched.
im=base.transform(base.size,Image.Transform.AFFINE,(1,float(shear),float(-shear*1100),0,1,0),Image.Resampling.BICUBIC);im.save(p/'deskewed_display.png')
result=dict(um_per_pixel=float(100/pitch),pixels_per_100um=float(pitch),dx_dy=float(shear),tilt_degrees_from_vertical=float(np.degrees(np.arctan(-shear))),fit_rms_px=float(np.sqrt(np.mean(r[keep]**2))),note='Refined long-stem fit. Deskewed display removes x shear only; not a full 2D calibration. Source TIFF unchanged.')
(p/'calibration_corrected.json').write_text(json.dumps(result,indent=2))
