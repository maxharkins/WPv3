import json,math,csv
import numpy as np
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
p=Path('calibration_output');profile=json.loads(Path('calibration/objective-profiles.json').read_text())[0];c20=profile['Coefficient_um'];c10=1650.0
measure=[]
for zoom,file in [(1,p/'calibration_corrected.json'),(2,p/'frame00003/calibration.json'),(10,p/'frame00004/calibration.json'),(40,p/'frame00005/calibration.json')]:
 r=json.loads(file.read_text());measure.append((zoom,2048*r['um_per_pixel']))
old=[(1,500,1250),(1.3,400,1302),(2,300,1496),(4,150,1502),(8,90,1790),(16,40,1598)]
im=Image.new('RGB',(1800,1100),'#fafbfd');d=ImageDraw.Draw(im)
def font(n):return ImageFont.truetype('C:/Windows/Fonts/arial.ttf',n)
d.text((90,35),'Objective calibration: field width versus ScanImage zoom',font=font(36),fill='#182433');d.text((90,90),'10x: provisional 1650 / zoom um     |     20x: existing 820.107 / zoom um',font=font(25),fill='#475567')
colors=['#007a9c','#c8581c']
for x0,x1,zmin,zmax,ymax,step in [(105,855,1,10,1800,300),(1005,1750,10,40,180,30)]:
 top,bottom=200,850
 def xy(z,f):return (x0+(z-zmin)/(zmax-zmin)*(x1-x0),bottom-f/ymax*(bottom-top))
 for val in range(0,ymax+1,step):
  yy=xy(zmin,val)[1];d.line((x0,yy,x1,yy),fill='#dce3e9',width=1);d.text((x0-65,yy-11),str(val),font=font(20),fill='#465468')
 ticks=range(1,11) if zmin==1 else range(10,41,5)
 for z in ticks:
  xx=xy(z,0)[0];d.line((xx,bottom,xx,bottom+7),fill='#465468',width=2);d.text((xx-10,bottom+14),str(z),font=font(21),fill='#465468')
 d.line((x0,top,x0,bottom,x1,bottom),fill='#465468',width=2)
 d.text((x0+230,900),'ScanImage zoom',font=font(25),fill='#182433');d.text((x0,155),'Field width (um)',font=font(23),fill='#182433')
 for c,col in [(c10,colors[0]),(c20,colors[1])]:
  pts=[xy(z,c/z) for z in np.linspace(zmin,zmax,1000)];d.line(pts,fill=col,width=4)
 for z,f in measure:
  if zmin<=z<=zmax:
   xx,yy=xy(z,f);d.ellipse((xx-7,yy-7,xx+7,yy+7),fill=colors[0],outline='white',width=2)
 for z,dist,px in old:
  if zmin<=z<=zmax:
   xx,yy=xy(z,2048*dist/px);d.rectangle((xx-6,yy-6,xx+6,yy+6),fill=colors[1],outline='white',width=1)
d.line((110,985,160,985),fill=colors[0],width=4);d.text((175,970),'10x curve + current ruler measurements (circles)',font=font(23),fill=colors[0]);d.line((950,985,1000,985),fill=colors[1],width=4);d.text((1015,970),'20x curve + original measurements (squares)',font=font(23),fill=colors[1]);d.text((90,1030),'Square image width; Y scale unverified. Zoom-40 point assumes 10 um tick spacing. Profiles unchanged.',font=font(22),fill='#526174');im.save(p/'objective_curves.png')
with (p/'objective_curves.csv').open('w',newline='') as f:
 w=csv.writer(f);w.writerow(['zoom','10x_provisional_fov_um','20x_existing_fov_um']);w.writerows((z,c10/z,c20/z) for z in [1,1.3,2,4,8,10,16,20,40])
print('10x measurements:',measure)
