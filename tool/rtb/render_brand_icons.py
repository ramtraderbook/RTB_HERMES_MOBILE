#!/usr/bin/env python3
"""Render the Neural R brand assets with Pillow; run from the repository root."""
from pathlib import Path
import hashlib
import math
from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
BRAND = ROOT / 'assets/branding'
RES = ROOT / 'android/app/src/main/res'
MAIN = 'M33 31h22c13 0 21 7 21 18 0 8-5 14-13 17l12 12H63L47 61h7c8 0 13-4 13-12s-5-10-13-10H42v39h-9z'
DETAIL = 'M50 47 62 59 59 62 47 50z'
CIRCLE = 'M53 49a3 3 0 1 1-6 0a3 3 0 1 1 6 0z'

def svg():
    return f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 108 108"><path fill="#F8F8FB" fill-rule="evenodd" d="{MAIN}"/><path fill="#F8F8FB" d="{DETAIL}"/><circle fill="#F8F8FB" cx="50" cy="49" r="3"/></svg>\n'

# Cubic segments are sampled at a fixed resolution, then supersampled and
# downsampled. Coordinates are the exact artboard geometry.
def points():
    p = [(33,31),(55,31)]
    def cubic(c1,c2,end):
        x,y=p[-1]
        for i in range(1,33):
            t=i/32; u=1-t
            p.append((u**3*x+3*u*u*t*c1[0]+3*u*t*t*c2[0]+t**3*end[0],u**3*y+3*u*u*t*c1[1]+3*u*t*t*c2[1]+t**3*end[1]))
    cubic((68,31),(76,38),(76,49)); cubic((76,57),(71,63),(63,66))
    p.extend([(75,78),(63,78),(47,61),(54,61)])
    cubic((62,61),(67,57),(67,49)); cubic((67,41),(62,39),(54,39))
    p.extend([(42,39),(42,78),(33,78)])
    return p

def render(size, background=False, rounded=False, ink='#F8F8FB'):
    s=4; n=size*s
    if background:
        image=Image.new('RGBA',(n,n)); pix=image.load()
        for y in range(n):
            for x in range(n):
                t=(x+y)/(2*max(n-1,1)); pix[x,y]=(round(18+61*t),round(26+44*t),round(58+171*t),255)
        if rounded:
            mask=Image.new('L',(n,n)); ImageDraw.Draw(mask).ellipse((0,0,n-1,n-1),fill=255); image.putalpha(mask)
    else: image=Image.new('RGBA',(n,n))
    draw=ImageDraw.Draw(image)
    xy=lambda p: [(round(x*n/108),round(y*n/108)) for x,y in p]
    draw.polygon(xy(points()),fill=ink)
    draw.polygon(xy([(50,47),(62,59),(59,62),(47,50)]),fill=ink)
    draw.ellipse((47*n/108,46*n/108,53*n/108,52*n/108),fill=ink)
    return image.resize((size,size),Image.Resampling.LANCZOS)

def vector():
    return f'''<?xml version="1.0" encoding="utf-8"?>
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    <path android:fillColor="#F8F8FB" android:fillType="evenOdd" android:pathData="{MAIN}" />
    <path android:fillColor="#F8F8FB" android:pathData="{DETAIL}" />
    <path android:fillColor="#F8F8FB" android:pathData="{CIRCLE}" />
</vector>
'''

def main():
    for name in ['rtb_neural_r.svg','rtb_neural_r_mono.svg','rtb_neural_r_adaptive_foreground.svg']:
        (BRAND/name).write_text(svg(),encoding='utf-8')
    for name in ['ic_launcher_foreground.xml','ic_launcher_monochrome.xml']:
        (RES/'drawable'/name).write_text(vector(),encoding='utf-8')
    render(512, ink='#4F46E5').save(BRAND/'rtb_neural_r.png')
    render(512,True).save(BRAND/'rtb_neural_r_icon.png')
    render(512,True).save(ROOT/'assets/icon/play_store_512.png')
    render(288).save(RES/'drawable-nodpi/splash_logo.png')
    for density,size in [('mdpi',48),('hdpi',72),('xhdpi',96),('xxhdpi',144),('xxxhdpi',192)]:
        for name in ['ic_launcher','ic_launcher_round']:
            render(size,True,name.endswith('_round')).save(RES/f'mipmap-{density}'/f'{name}.png')
    guard=BRAND/'android-launcher-splash.sha256'
    paths=[line.split('  ',1)[1] for line in guard.read_text(encoding='utf-8').splitlines() if line.strip()]
    guard.write_bytes(''.join(f'{hashlib.sha256((ROOT/p).read_bytes()).hexdigest()}  {p}\n' for p in paths).encode('utf-8'))

if __name__ == '__main__': main()
