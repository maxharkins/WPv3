import numpy as np,json
from PIL import Image,ImageDraw,ImageFont
from pathlib import Path
p=Path('calibration_output/frame00003');a=np.load(p/'data.npy');z=np.log1p(np.maximum(a,0));obs=[]
# Fit the common upper stems of confirmed 50-um marks A,C,E.
# B,D,F extend above this band; their top ends are not required.
for y in range(665,881,8):
 v=np.mean(z[y-5:y+6],axis=0);v-=np.convolve(v,np.ones(31)/31,'same')
 for k in [0,2,4]:
  pred=548+125*k-.018*(y-780);xs=np.arange(round(pred)-6,round(pred)+7);idx=np.argmax(v[xs]);x=float(xs[idx]);strength=v[int(x)]
  if strength>.07:obs.append((k,y,x,strength))
for y in range(1160,1371,10):
 v=np.mean(z[y-5:y+6],axis=0);v-=np.convolve(v,np.ones(31)/31,'same')
 for k in [0,3,6]:
  pred=548+125*k-.018*(y-780);xs=np.arange(round(pred)-5,round(pred)+6);x=float(xs[np.argmax(v[xs])])
  if v[int(x)]>.12:obs.append((k,y,x,float(v[int(x)])))
obs=np.array(obs);X=np.column_stack([np.ones(len(obs)),obs[:,0],obs[:,1]-1000]);keep=np.ones(len(obs),bool)
for _ in range(6):
 c=np.linalg.lstsq(X[keep],obs[keep,2],rcond=None)[0];r=obs[:,2]-X@c;keep=np.abs(r)<2.5
origin,pitch,shear=c;scale=50/pitch
print('fit',c,'scale',scale,'rms',np.sqrt(np.mean(r[keep]**2)),'n',sum(keep))
# Validate line centers independently in lower bands.
for y0,y1 in [(1160,1220),(1300,1360)]:
 v=np.mean(z[y0:y1],axis=0);v-=np.convolve(v,np.ones(31)/31,'same');out=[]
 for k in [0,3,6]:
  pred=origin+k*pitch+shear*((y0+y1)/2-1000);xs=np.arange(round(pred)-8,round(pred)+9);x=xs[np.argmax(v[xs])];out.append((k,round(float(x-pred),2)))
 print('lower validation',y0,out)
# Keep raw image unchanged; logarithmic contrast is display-only.
b=z-np.median(z,axis=1)[:,None];disp=np.uint8(np.clip((b+.35)/2.1,0,1)*255);base=Image.fromarray(disp).convert('RGB');base.save(p/'contrast_display.png')
crop=(450,620,1320,1490);left=base.crop(crop);right=left.copy();d=ImageDraw.Draw(right);font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',21);sf=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',17)
for j in range(31):
 major=j%10==5;mid=j%5==0;color='#65ff90' if major else '#ffd45c' if mid else '#35d9ec'
 y0=655 if mid else 940;y1=1470 if major else 1380 if mid else 1140
 def pt(y):return(origin+j*pitch/5+shear*(y-1000)-450,y-620)
 d.line([pt(y0),pt(y1)],fill=color,width=1)
 if mid:
  x,y=pt(y0);d.text((x-7,3),'ABCDEFG'[j//5],fill=color,font=sf)
out=Image.new('RGB',(1760,985),(18,21,27));out.paste(left,(0,70));out.paste(right,(890,70));d=ImageDraw.Draw(out);d.text((15,15),'Ruler | enhanced display contrast',fill='white',font=font);d.text((905,15),'Tilt-fitted overlay | cyan 10, yellow 50, green 100 um',fill='white',font=sf);d.text((15,950),f'{scale:.4f} um/pixel | 50 um = {pitch:.2f} px | tilt {np.degrees(np.arctan(-shear)):.2f} degrees from vertical',font=font,fill='white');out.save(p/'overlay.png')
base.transform(base.size,Image.Transform.AFFINE,(1,float(shear),float(-shear*1000),0,1,0),Image.Resampling.BICUBIC).save(p/'deskewed_display.png')
result=dict(um_per_pixel=float(scale),pixels_per_10um=float(pitch/5),pixels_per_50um=float(pitch),pixels_per_100um=float(2*pitch),dx_dy=float(shear),fit_rms_px=float(np.sqrt(np.mean(r[keep]**2))),accepted_samples=int(sum(keep)),origin_x_at_y1000=float(origin),note='User confirmed A-G are spaced 50 um; B,D,F major. Fit uses upper A,C,E stems. Y scale unverified. Source TIFF untouched; deskewed copy is display only.')
(p/'calibration.json').write_text(json.dumps(result,indent=2))

