"""Display a validated 96x96 RGB565 framebuffer on the RK desktop."""
import argparse
import struct
from pathlib import Path

SIZE=96

def decode(path):
    from PIL import Image
    raw=path.read_bytes()
    if len(raw)!=SIZE*SIZE*2:
        raise ValueError('Expected exactly 18432 RGB565 bytes')
    rgb=bytearray()
    for pixel, in struct.iter_unpack('<H',raw):
        r,g,b=pixel>>11,(pixel>>5)&63,pixel&31
        rgb.extend(((r<<3)|(r>>2),(g<<2)|(g>>4),(b<<3)|(b>>2)))
    return Image.frombytes('RGB',(SIZE,SIZE),bytes(rgb))

def compose(image,width,height):
    from PIL import Image
    if min(width,height)<=0 or max(width,height)>8192:
        raise ValueError('Invalid display dimensions')
    side=min(width,height)
    canvas=Image.new('RGB',(width,height))
    canvas.paste(image.resize((side,side),Image.Resampling.NEAREST),((width-side)//2,(height-side)//2))
    return canvas

def fullscreen(image):
    import tkinter as tk
    from PIL import ImageTk
    root=tk.Tk()
    root.title('FACE96')
    root.attributes('-fullscreen',True)
    root.bind('<Escape>',lambda _:root.destroy())
    preview=ImageTk.PhotoImage(compose(image,root.winfo_screenwidth(),root.winfo_screenheight()))
    tk.Label(root,image=preview,borderwidth=0).pack(fill='both',expand=True)
    root.mainloop()

def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('input',type=Path)
    mode=ap.add_mutually_exclusive_group(required=True)
    mode.add_argument('--png',type=Path)
    mode.add_argument('--fullscreen',action='store_true')
    ap.add_argument('--width',type=int,default=1920)
    ap.add_argument('--height',type=int,default=1080)
    a=ap.parse_args()
    image=decode(a.input)
    if a.fullscreen:
        fullscreen(image)
    else:
        compose(image,a.width,a.height).save(a.png)
if __name__=='__main__':
    main()
