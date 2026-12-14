import numpy as np
from PIL import Image, ImageDraw
p=r'C:\Users\SCIENTIFICA\Box\Zhang&Brown\Scan Objects\STLs\violin.stl'
f=open(p,'rb'); f.seek(80); count=int.from_bytes(f.read(4),'little')
a=np.fromfile(f,dtype=np.dtype([('n','<f4',3),('v','<f4',(3,3)),('attr','<u2')]),count=count)
v=a['v'].reshape(-1,3); lo=v.min(0); hi=v.max(0)
w,h=340,900
px=np.clip(((v[:,0]-lo[0])/(hi[0]-lo[0])*(w-1)).astype(int),0,w-1)
py=np.clip(((hi[2]-v[:,2])/(hi[2]-lo[2])*(h-1)).astype(int),0,h-1)
can=Image.new('RGB',(w*2,h+40),'white')
for i,sign in enumerate([1,-1]):
 d=np.full((h,w),-np.inf); np.maximum.at(d,(py,px),v[:,1]*sign)
 mask=np.isfinite(d); val=np.zeros_like(d); val[mask]=(d[mask]- (lo[1] if sign==1 else -hi[1]))/(hi[1]-lo[1]); rgb=np.full((h,w,3),245,dtype=np.uint8); rgb[mask]=np.stack([70+val[mask]*170,50+val[mask]*150,30+val[mask]*100],1).astype(np.uint8)
 can.paste(Image.fromarray(rgb),(i*w,40))
ImageDraw.Draw(can).text((10,10),'Looking from +Y (left) / -Y (right)',fill='black')
can.save(r'output\violin\orientation.png')
