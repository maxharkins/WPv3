import numpy as np,json,csv
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
p=Path('calibration_output');zooms=np.array([1.,2.,10.,40.]);scales=np.array([json.loads((p/'calibration_corrected.json').read_text())['um_per_pixel'],json.loads((p/'frame00003/calibration.json').read_text())['um_per_pixel'],json.loads((p/'frame00004/calibration.json').read_text())['um_per_pixel'],1/49.4]);widths=2048*scales;coeffs=zooms*widths;C=coeffs.mean();pred=C/zooms;res=widths-pred;pct=100*res/pred
result=dict(objective='10x',coefficient_um=float(C),equation='FOV_um = Coefficient_um / zoomFactor',method='Arithmetic mean of zoom * measured field width; same method as existing 20x calibration',measurements=[dict(zoom=float(z),measured_fov_um=float(m),predicted_fov_um=float(f),residual_um=float(r),residual_percent=float(e),um_per_pixel=float(s),source='User: 49.4 px/um' if z==40 else 'Image ruler fit') for z,m,f,r,e,s in zip(zooms,widths,pred,res,pct,scales)],note='Provisional X/ruler-axis calibration. Y unverified. No runtime objective profile changed.')
(p/'10x_fit_user_zoom40.json').write_text(json.dumps(result,indent=2));print(json.dumps(result,indent=2))
with (p/'10x_fit_user_zoom40.csv').open('w',newline='') as o:
 w=csv.writer(o);w.writerow(['zoom','measured_fov_um','fitted_fov_um','residual_um','residual_percent']);w.writerows(zip(zooms,widths,pred,res,pct))
im=Image.new('RGB',(1800,1100),'#fafbfd');d=ImageDraw.Draw(im)
def font(n):return ImageFont.truetype('C:/Windows/Fonts/arial.ttf',n)
d.text((80,25),'10x objective calibration | corrected zoom-40 measurement',font=font(33),fill='#182433');d.text((80,80),f'FOV = {C:.6f} / zoom um     |     zoom 40: user measurement 49.4 px/um',font=font(26),fill='#475567')
# Main fit, logarithmic zoom axis and linear field width.
left,right,top,bottom=110,930,190,780
import math
def xy(z,v):return(left+math.log10(z)/math.log10(40)*(right-left),bottom-v/1800*(bottom-top))
for val in range(0,1801,300):
 yy=xy(1,val)[1];d.line((left,yy,right,yy),fill='#dce3e9');d.text((left-65,yy-12),str(val),font=font(21),fill='#465468')
for z in [1,2,4,10,20,40]:
 xx=xy(z,0)[0];d.text((xx-12,bottom+15),str(z),font=font(22),fill='#465468')
d.line((left,top,left,bottom,right,bottom),fill='#465468',width=2);d.text((left,145),'Field width (um)',font=font(25),fill='#182433');d.text((290,835),'ScanImage zoom (logarithmic axis)',font=font(24),fill='#182433')
d.line([xy(z,C/z) for z in np.geomspace(1,40,700)],fill='#007a9c',width=4)
for z,m in zip(zooms,widths):
 xx,yy=xy(z,m);d.ellipse((xx-7,yy-7,xx+7,yy+7),fill='#007a9c',outline='white',width=2)
left,right,top,bottom=1100,1730,190,780
for val in [-1,-.5,0,.5,1]:
 yy=bottom-(val+1)/2*(bottom-top);d.line((left,yy,right,yy),fill='#78899c' if val==0 else '#dce3e9',width=2 if val==0 else 1);d.text((left-65,yy-12),f'{val:g}',font=font(21),fill='#465468')
d.text((left,145),'Residual: (measured - fitted) / fitted (%)',font=font(23),fill='#182433')
for i,(z,v) in enumerate(zip(zooms,pct)):
 xx=left+(i+.5)/4*(right-left);yy=bottom-(v+1)/2*(bottom-top);zero=(top+bottom)/2;col='#007a9c' if v>=0 else '#c8581c';d.rectangle((xx-28,min(yy,zero),xx+28,max(yy,zero)),fill=col);d.text((xx-40,yy-32 if v>=0 else yy+8),f'{v:+.3f}',font=font(22),fill=col);d.text((xx-15,bottom+15),str(int(z)),font=font(22),fill='#465468')
d.text((1250,835),'ScanImage zoom',font=font(24),fill='#182433');d.text((80,930),'Fit method: equal weight to each zoom-normalized field width (zoom x FOV).',font=font(24),fill='#475567');d.text((80,980),f'Maximum absolute residual: {max(abs(pct)):.3f}%   |   2048-pixel image width   |   perpendicular scale unverified',font=font(24),fill='#475567');d.text((80,1030),'Existing 20x and runtime 10x profiles unchanged; this plot defines the proposed 10x coefficient.',font=font(23),fill='#475567');im.save(p/'10x_fit_user_zoom40.png')
