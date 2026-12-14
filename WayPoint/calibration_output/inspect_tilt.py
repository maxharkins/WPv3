import numpy as np
from PIL import Image
z=np.log1p(np.maximum(np.load('calibration_output/data.npy'),0))
# Profile on each long tick in upper blank area.
for x in [416,541,666,791]:
 v=np.mean(z[700:960,x-2:x+3],axis=1)
 print(x,[(y,round(float(np.mean(v[y-700:y-700+10])),2)) for y in range(740,850,10)])
Image.open('calibration_output/log.png').crop((390,700,850,1290)).resize((920,1180)).save('calibration_output/tilt_detail.png')
