exec(open(r'output\violin\inspect.py').read().split('w,h=')[0])
w,h=420,1100
can=Image.new('RGB',(2*w,h+35),'white')
for side,sign in enumerate([1,-1]):
 im=Image.new('RGB',(w,h),(240,240,240)); draw=ImageDraw.Draw(im)
 vv=a['v']; proj=np.stack([(vv[:,:,0]-lo[0])/(hi[0]-lo[0])*(w-20)+10,(hi[2]-vv[:,:,2])/(hi[2]-lo[2])*(h-20)+10],2).astype(int)
 order=np.argsort(vv[:,:,1].mean(1)*sign)
 normals=a['n']; shade=np.clip(np.abs(normals[:,1])*.6+normals[:,2]*.2+.2,0,1)
 for k in order:
  c=int(60+shade[k]*170); draw.polygon([tuple(q) for q in proj[k]],fill=(c,int(c*.85),int(c*.65)))
 can.paste(im,(side*w,35))
ImageDraw.Draw(can).text((10,10),'+Y view (left), -Y view (right)',fill='black')
can.save(r'output\violin\surfaces.png')
