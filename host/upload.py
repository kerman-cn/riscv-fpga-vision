"""Upload an arbitrary image to the FACE96 v2 loader, 115200 8N1."""
import argparse
import hashlib
import json
import re
import struct
import time
import zlib
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
READY=b'FACE96_LOAD_READY v=2'
FRAME=struct.Struct('<cIII')
PASS=re.compile(rb'FACE96_PASS case=(\d+) profile=0 jobs=1078 boxes=(\d+) hw_cycles=([0-9A-F]{16}) total_cycles=([0-9A-F]{16})')
BOX=re.compile(rb'FACE96_BOX idx=(\d+) x1=(\d+) y1=(\d+) x2=(\d+) y2=(\d+) score=(\d+)')

def require(condition,message):
    if not condition:
        raise ValueError(message)

def prepare_image(path):
    import cv2
    import numpy as np
    encoded=Path(path).read_bytes()
    require(bool(encoded),'Empty image file')
    try:
        image=cv2.imdecode(np.frombuffer(encoded,dtype=np.uint8),cv2.IMREAD_COLOR)
    except cv2.error as error:
        raise ValueError('Unreadable image') from error
    require(image is not None,'Unreadable image')
    height,width=image.shape[:2]
    require(max(width,height)<=16384,'Image dimensions exceed 16384 pixels')
    gain=96/max(width,height)
    nw,nh=max(1,round(width*gain)),max(1,round(height*gain))
    scaled=cv2.resize(image,(nw,nh),interpolation=cv2.INTER_LINEAR) if (nw,nh)!=(width,height) else image
    left,top=(96-nw)//2,(96-nh)//2
    canvas=cv2.copyMakeBorder(scaled,top,96-nh-top,left,96-nw-left,cv2.BORDER_CONSTANT,value=(114,114,114))
    pixels=canvas[:,:,::-1].tobytes()
    quantized=bytes((v*127+127)//255 for v in pixels)
    rgb565=b''.join(struct.pack('<H',(r>>3)<<11|(g>>2)<<5|(b>>3))
                    for r,g,b in zip(pixels[::3],pixels[1::3],pixels[2::3],strict=True))
    return quantized,rgb565

def payload(image):
    root=ROOT/'payload'
    manifest=json.loads((root/'manifest.json').read_text())
    for name,row in zip(('assets.bin','stream.bin'),manifest['cases'][0][:2],strict=True):
        data=(root/name).read_bytes()
        require(row['file']==name and len(data)==row['bytes'] and
                hashlib.sha256(data).hexdigest()==row['sha256'] and
                zlib.crc32(data)==row['crc32'],f'Payload integrity: {name}')
        yield data
    yield from prepare_image(image)

def exchange(port,image,regions,log,run_timeout=180):
    case_id=0

    def read(seconds):
        deadline=time.monotonic()+seconds
        line=bytearray()
        while time.monotonic()<deadline:
            part=port.read_until(b'\n',160-len(line))
            line.extend(part)
            if line.endswith(b'\n'):
                out=bytes(line).strip()
                print(out.decode('ascii','backslashreplace'),file=log,flush=True)
                if out.startswith(b'FACE96_FAIL'):
                    raise ValueError(out.decode())
                return out
            require(len(line)<160,'Unexpected UART line length')
        raise TimeoutError('Timed out waiting for FPGA UART response')

    def send(data):
        require(port.write(data)==len(data),'Short serial write')

    send(b'?')
    require(read(25)==READY,'Expected FACE96 loader ready. Reset the FPGA before uploading.')
    send(b'b'+struct.pack('<2I',zlib.crc32(regions[2]),zlib.crc32(regions[3])))
    line=read(5)
    if line==READY:  # A boot announcement may precede the response to '?'.
        line=read(5)
    require(line==f'FACE96_LOAD_BEGIN {case_id}'.encode(),'Case handshake failed')
    block=0
    for region in regions:
        for pos in range(0,len(region),256):
            data=region[pos:pos+256]
            packet=FRAME.pack(b'w',block,len(data),zlib.crc32(data))+data
            for retry in range(3):
                send(packet)
                line=read(5)
                if line==f'FACE96_LOAD_ACK {block}'.encode():
                    break
                require(line==f'FACE96_LOAD_BADCRC {block}'.encode(),f'Unexpected response for block {block}: {line!r}')
            else:
                raise ValueError(f'CRC retry exhausted at block {block}')
            block+=1
            if block%1000==0:
                print(f'DDR verified blocks {block}',flush=True)

    send(b'g')
    require(read(5)==b'FACE96_LOAD_VERIFIED','DDR commit rejected')
    require(read(5)==f'FACE96_BEGIN case={case_id} profile=0 jobs=1078'.encode(),'Inference start rejected')
    boxes=[]
    deadline=time.monotonic()+run_timeout
    while True:
        line=read(max(.01,deadline-time.monotonic()))
        match=BOX.fullmatch(line)
        if not match:
            break
        fields=list(map(int,match.groups()))
        require(fields[0]==len(boxes) and len(boxes)<100,'Box index mismatch')
        boxes.append(fields[1:])
    require(line==b'FACE96_DISPLAY_READY width=96 height=96','Missing FPGA framebuffer commit')
    match=PASS.fullmatch(read(max(.01,deadline-time.monotonic())))
    require(match is not None and int(match[1])==case_id and int(match[2])==len(boxes),'Invalid inference completion')
    require(all(0<=b[0]<=b[2]<=96*65536 and 0<=b[1]<=b[3]<=96*65536 and 4915<b[4]<=32768 for b in boxes),'Invalid FPGA boxes')
    cycles_ai,cycles_total=(int(match[i],16) for i in (3,4))
    require(0<cycles_ai<=cycles_total,'Invalid cycle accounting')
    return dict(image=str(image),blocks=block,boxes=boxes,cycles_ai=cycles_ai,cycles_total=cycles_total,
                seconds_at_25mhz=cycles_total/25_000_000)

def main():
    import serial
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--port',required=True)
    p.add_argument('--image',type=Path,required=True)
    p.add_argument('--log',type=Path,required=True)
    p.add_argument('--run-timeout',type=float,default=180)
    a=p.parse_args()
    try:
        require(a.run_timeout>0,'Run timeout must be positive')
        regions=list(payload(a.image))
    except (ValueError,OSError) as error:
        p.exit(1,f'{error}\n')
    try:
        with a.log.open('x',encoding='utf-8') as log, serial.Serial(a.port,115200,timeout=.25,write_timeout=5) as port:
            port.reset_input_buffer()
            result=exchange(port,a.image,regions,log,a.run_timeout)
            print(json.dumps(result),file=log)
        print(json.dumps(result,indent=2))
    except (ValueError,OSError,serial.SerialException) as error:
        p.exit(1,f'{error}\nReset the FPGA before retrying.\n')

if __name__=='__main__':
    main()
