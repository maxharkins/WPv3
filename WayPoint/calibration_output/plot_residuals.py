import json,csv
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
p=Path('calibration_output');c=2*json.loads(Path('calibration/objective-profiles.json').read_text())[0]['Coefficient_um'];rows=[]
for zoom,file in [(1,p/'calibration_corrected.json'),(2,p/'frame00003/calibration.json'),(10,p/'frame00004/calibration.json'),(40,p/'frame00005/calibration.json')]:
 m=2048*json.loads(file.read_text())['um_per_pixel'];pred=c/zoom;rows.append((zoom,m,pred,m-pred,100*(m-pred)/pred))
im=Image.new('RGB',(1600,950),'#fafbfd');d=ImageDraw.Draw(im)
def f(n):return ImageFont.truetype('C:/Windows/Fonts/arial.ttf',n)
d.text((75,28),'10x ruler residuals against 2 x the existing 20x calibration',font=f(32),fill='#182433');d.text((75,80),f'Residual = measured field width - {c:.6f} / zoom um',font=f(24),fill='#475567')
for left,right,limit,idx,title in [(100,750,10,3,'Field-width residual (um)'),(925,1550,3,4,'Relative residual (%)')]:
 top,bottom=200,700
 def xy(i,v):return(left+(i+.5)/4*(right-left),bottom-(v+limit)/(2*limit)*(bottom-top))
 for t in [-limit,-limit/2,0,limit/2,limit]:
  yy=xy(0,t)[1];d.line((left,yy,right,yy),fill='#78899c' if t==0 else '#dce3e9',width=2 if t==0 else 1);d.text((left-60,yy-12),f'{t:g}',font=f(21),fill='#465468')
 d.text((left,145),title,font=f(25),fill='#182433')
 for i,row in enumerate(rows):
  v=row[idx];xx,yy=xy(i,v);zero=xy(i,0)[1];col='#007a9c' if v>=0 else '#c8581c';d.rectangle((xx-32,min(yy,zero),xx+32,max(yy,zero)),fill=col);d.text((xx-40,yy-30 if v>=0 else yy+8),f'{v:+.3f}',font=f(22),fill=col);d.text((xx-15,bottom+15),str(row[0]),font=f(23),fill='#182433')
 d.text((left+210,755),'ScanImage zoom',font=f(24),fill='#182433')
d.text((75,825),'Positive = wider field than predicted; negative = narrower. Zoom positions are categorical.',font=f(23),fill='#475567');d.text((75,870),'Zoom 40 remains provisional: broad bands and assumed 10 um spacing. Original calibration unchanged.',font=f(22),fill='#475567');im.save(p/'residuals_twice_20x.png')
with (p/'residuals_twice_20x.csv').open('w',newline='') as out:
 w=csv.writer(out);w.writerow(['zoom','measured_fov_um','twice_20x_fov_um','residual_um','residual_percent']);w.writerows(rows)
print(rows)
