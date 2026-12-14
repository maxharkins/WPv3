import numpy as np
from PIL import Image
p='calibration_output/frame00003/';a=np.load(p+'data.npy');z=np.log1p(np.maximum(a,0)); b=z-np.median(z,axis=1)[:,None]; print(np.percentile(b,[1,50,90,99,99.9])); im=Image.fromarray(np.uint8(np.clip((b+.12)/1.4,0,1)*255));im.save(p+'enhanced.png');im.crop((430,600,1320,1470)).resize((890,870)).save(p+'detail.png')
for y0,y1 in [(700,850),(1170,1240),(1360,1390),(1010,1080)]:
 v=np.median(b[y0:y1],axis=0);v-=np.convolve(v,np.ones(31)/31,'same');peaks=[]
 for x in range(450,1310):
  if v[x]==max(v[x-8:x+9]) and v[x]>.08:peaks.append((x,round(float(v[x]),2)))
 print(y0,peaks)
# Compare periodic ruler evidence over separate horizontal bands.
for y0,y1 in [(650,850),(900,960),(1000,1100),(1150,1250),(1300,1380)]:
 v=np.mean(z[y0:y1],axis=0);v-=np.convolve(v,np.ones(81)/81,'same');xs=np.arange(580,1270);v=v[xs];v-=v.mean();scores=[]
 for period in np.arange(10,50,.05):
  score=abs(np.sum(v*np.exp(2j*np.pi*xs/period)))/len(xs);scores.append((score,period))
 print('period',y0,sorted(scores,reverse=True)[:4])
# Box average for visibility, 4 x 4 without moving features.
im=Image.open(p+'enhanced.png');im.resize((512,512),Image.Resampling.BOX).resize((2048,2048)).crop((440,620,1320,1460)).save(p+'denoised.png')
