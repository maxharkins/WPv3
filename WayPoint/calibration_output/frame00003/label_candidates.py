from PIL import Image,ImageDraw,ImageFont
im=Image.open('calibration_output/frame00003/log.png').convert('RGB').crop((430,600,1330,1510));d=ImageDraw.Draw(im);font=ImageFont.truetype('C:/Windows/Fonts/arial.ttf',24)
for label,x in zip('ABCDEFG',[548,673,798,923,1048,1173,1298]):
 xx=x-430;d.text((xx-9,8),label,font=font,fill='#65ff90');d.line((xx,40,xx,270),fill='#65ff90',width=1)
im.save('calibration_output/frame00003/selection.png')
