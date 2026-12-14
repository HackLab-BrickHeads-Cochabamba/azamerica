import sys, subprocess, struct, re, os
from concurrent.futures import ProcessPoolExecutor
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

APP="/home/ale/project/azamerica/work/v235_app.bin"; LOAD=0x802B0000; CAVE=0x80A68000
LIMIT=3267424; PAINT_HOOK=0x8051F770; OPEN_HOOK=0x80770538
src=open("/home/ale/project/azamerica/s926_openwatch8.s").read()
SHIM="    .rept   12\n    addiu   $zero, $zero, 0\n    .endr\n"
stock=open(APP,"rb").read()
def jw(d): return 0x08000000|((d>>2)&0x03FFFFFF)

def one(k):
    text=src.replace(SHIM, ("    .rept   %d\n    addiu   $zero, $zero, 0\n    .endr\n"%k) if k else "")
    s=f"/tmp/p8_{k}.s"; o=f"/tmp/p8_{k}.o"; b=f"/tmp/p8_{k}.bin"
    open(s,"w").write(text)
    subprocess.run(["llvm-mc","-triple=mipsel","-mcpu=mips32","-filetype=obj",s,"-o",o],check=True)
    subprocess.run(["llvm-objcopy","-O","binary","--only-section=.text",o,b],check=True)
    pay=open(b,"rb").read()
    t=subprocess.run(["llvm-objdump","-t",o],capture_output=True,text=True).stdout
    syms={n:int(re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 "+n+r"\n",t).group(1),16) for n in ("_start","paint_entry")}
    app=bytearray(stock); off=CAVE-LOAD
    app[off:off+len(pay)]=pay
    struct.pack_into("<II",app,OPEN_HOOK-LOAD,jw(CAVE+syms["_start"]),0)
    struct.pack_into("<II",app,PAINT_HOOK-LOAD,jw(CAVE+syms["paint_entry"]),0)
    s2=s926fw.lz_compress(bytes(app),"zip2006.exe","wine")
    return k, len(pay), len(s2), LIMIT-len(s2)

def main():
    ks=[1,2,3,4,5,6]
    with ProcessPoolExecutor(max_workers=6) as ex:
        res=sorted(ex.map(one,ks), key=lambda r:-r[3])
    print("k=0 payload=1013 stream=3267096 margin=+328", flush=True)
    for k,p,st,m in res: print("k=%2d payload=%4d stream=%7d margin=%+d"%(k,p,st,m), flush=True)
    print("best", res[0] if res[0][3]>328 else (0,1013,3267096,328), flush=True)

if __name__ == "__main__":
    main()
