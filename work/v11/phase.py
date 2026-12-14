import subprocess, os, sys, re, struct, shutil
base = "/home/ale/project/azamerica"
def assemble(k):
    src = open(f"{base}/s926_openwatch11.s").read()
    lines = src.splitlines()
    out = [ln for ln in lines if "addiu   $zero, $zero, 0" not in ln]
    final = []
    for ln in out:
        final.append(ln)
        if ln.strip() == ".globl  _start":
            for _ in range(k):
                final.append("    addiu   $zero, $zero, 0")
    text = "\n".join(final) + "\n"
    spath = f"{base}/work/v11/tmp.s"
    open(spath, "w").write(text)
    o = f"{base}/work/v11/tmp.o"
    b = f"{base}/work/v11/tmp.bin"
    r = subprocess.run(["llvm-mc","-triple=mipsel","-mcpu=mips32","-filetype=obj",spath,"-o",o], capture_output=True, text=True)
    if r.returncode != 0:
        return None, r.stderr
    r = subprocess.run(["llvm-objcopy","-O","binary","--only-section=.text",o,b], capture_output=True, text=True)
    if r.returncode != 0:
        return None, r.stderr
    return open(b,"rb").read(), None

sys.path.insert(0, base)
import s926fw
APP = f"{base}/work/v235_app.bin"
SRC = f"{base}/AZ_S926_V2.35_UP_20-01-2024.bin"
LOAD=0x802B0000; CAVE=0x80A68000; CAVE_END=0x80A693A4
stock = open(APP,"rb").read()

best = (-10**9, None)
for k in range(5, 6):
    pay, err = assemble(k)
    if err:
        print(k, "ASM ERR", err[:120]); continue
    app = bytearray(stock)
    off = CAVE-LOAD
    assert CAVE+len(pay)<=CAVE_END
    assert all(b==0 for b in app[off:CAVE_END-LOAD])
    app[off:off+len(pay)] = pay
    t = subprocess.run(["llvm-objdump","-t",f"{base}/work/v11/tmp.o"], capture_output=True, text=True).stdout
    def sym(name):
        return int(re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 "+name+r"\n", t).group(1),16)
    try:
        s = sym("_start"); pe = sym("paint_entry")
    except Exception as e:
        print(k, "SYM ERR", e); continue
    FOPEN_HOOK=0x8066AE0C; PAINT_HOOK=0x8051F770
    def jword(d): return 0x08000000 | ((d>>2)&0x03FFFFFF)
    for addr,dest in ((FOPEN_HOOK, CAVE+s),(PAINT_HOOK, CAVE+pe)):
        o = addr-LOAD
        struct.pack_into("<II", app, o, jword(dest), 0)
    img = s926fw.Image(SRC)
    try:
        out = s926fw.build_image(img, bytes(app), "zip2006.exe", "wine")
    except SystemExit as e:
        print(f"k={k:2d} BUILD ERR {str(e)[:80]}"); continue
    tmpout = f"{base}/work/v11/tmpout.bin"
    open(tmpout,"wb").write(out)
    ni = s926fw.Image(tmpout)
    margin = 3267424 - len(ni.app_stream)
    print(f"k={k:2d} payload={len(pay)} stream={len(ni.app_stream)} margin={margin}")
    if margin >= 0 and margin > best[0]:
        best = (margin, k)
        shutil.copy(f"{base}/work/v11/tmp.bin", f"{base}/s926_openwatch11.bin")
        open(f"{base}/work/v11/goodk.txt","w").write(str(k))

print("BEST", best)
if best[1] is not None:
    print("best k =", best[1], "margin", best[0])