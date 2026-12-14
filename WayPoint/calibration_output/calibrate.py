import numpy as np
from PIL import Image,ImageDraw,ImageFont
from pathlib import Path
p=Path('calibration_output'); a=np.load(p/'data.npy'); z=np.log1p(np.maximum(a,0))
# Long ticks in clean lower segment, robust against isolated bright scan rows.
for y0,y1 in [(1180,1250),(1100,1170),(970,1060)]:
 v=np.median(z[y0:y1],axis=0); v=v-np.convolve(v,np.ones(31)/31,'same')
 peaks=[]
 for x in range(400,850):
  if v[x]==max(v[x-5:x+6]) and v[x]>.12: peaks.append((x,round(float(v[x]),2)))
 print(y0,peaks)
Image.fromarray(np.uint8(np.clip((z-1.7)/5.9,0,1)*255)).crop((390,940,850,1280)).resize((920,680)).save(p/'detail.png')
# Fit the four clearly resolved 100-um marks across many horizontal bands.
obs=[]
for y in range(1090,1251,10):
 v=np.median(z[y-4:y+5],axis=0)
 for k in range(4):
  pred=411+124.7*k-.025*(y-1100)
  xs=np.arange(round(pred)-4,round(pred)+5); val=v[xs]
  x=float(xs[np.argmax(val)])
  obs.append((k,y,x))
obs=np.array(obs); X=np.column_stack([np.ones(len(obs)),obs[:,0],obs[:,1]-1100]); keep=np.ones(len(obs),bool)
for _ in range(4):
 coef=np.linalg.lstsq(X[keep],obs[keep,2],rcond=None)[0]; res=obs[:,2]-X@coef; keep=np.abs(res)<2.5
origin,pitch,shear=coef; small=pitch/10; scale=100/pitch
print('FIT',coef,'um_per_px',scale,'rms_px',np.sqrt(np.mean(res[keep]**2)),'kept',sum(keep))
# Independent short-tick check in the common stem band.
short=[]
for k in range(1,31):
 y=1015; pred=origin+k*small+shear*(y-1100)
 v=np.median(z[990:1040],axis=0); xs=np.arange(round(pred)-3,round(pred)+4); x=xs[np.argmax(v[xs])]
 short.append(float(x-pred))
print('small tick median absolute offset px',np.median(np.abs(short)))
import json
result=dict(um_per_pixel=float(scale),pixels_per_10um=float(small),pixels_per_100um=float(pitch),ruler_shear_dx_dy=float(shear),fit_rms_pixels=float(np.sqrt(np.mean(res[keep]**2))),fov_width_um=float(2048*scale),scope='Along ruler only; Y assumes square pixels',origin_x_at_y1100=float(origin),note='Relative zero chosen at leftmost fitted long tick. Original TIFF unchanged. Display uses logarithmic contrast.')
(p/'calibration.json').write_text(json.dumps(result,indent=2))
# Side-by-side crop: identical enhanced pixels, overlay only on right.
base=Image.open(p/'log.png').convert('RGB').crop((370,750,1550,1300)); out=Image.new('RGB',(2360,710),(18,21,27)); out.paste(base,(0,110));out.paste(base,(1180,110));d=ImageDraw.Draw(out)
font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',22); smallfont=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',17)
d.text((20,15),'Original pixels | logarithmic display contrast',font=font,fill='white'); d.text((1200,15),f'Fitted ruler overlay | {scale:.4f} um/pixel',font=font,fill='white')
d.text((20,55),'No new acquisition or hardware operation',font=smallfont,fill='#c0c8d0');d.text((1200,55),'Cyan: 10 um   Yellow: 50 um   Green: 100 um',font=smallfont,fill='white')
for k in range(91):
 ytop=960; yend=1075 if k%5 else (1260 if k%10==0 else 1195)
 color='#65ff90' if k%10==0 else ('#ffd45c' if k%5==0 else '#35d9ec')
 def coord(y):return (1180+origin+k*small+shear*(y-1100)-370,110+y-750)
 if coord(ytop)[0]>2350:break
 # End-point brackets preserve visibility of original tick interiors.
 for yy in (ytop,yend):
  xx,oy=coord(yy);d.line((xx-4,oy,xx+4,oy),fill=color,width=2)
 xx,oy=coord(ytop);d.line((xx,oy-16,xx,oy),fill=color,width=1)
 if k%10==0:d.text((xx-14,oy-42),str(k*10),fill=color,font=smallfont)
d.text((20,675),f'100 um = {pitch:.2f} px | 10 um = {small:.3f} px | Relative ruler coordinates; perpendicular scale unverified',font=font,fill='white')
out.save(p/'overlay.png')
