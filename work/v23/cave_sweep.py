import sys, os, re, struct, subprocess
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw
from multiprocessing import Pool

ROOT = "/home/ale/project/azamerica"
APP = ROOT + "/work/v235_app.bin"
SRC_S = ROOT + "/s926_wadframe23.s"
LOAD = 0x802B0000
PAINT_HOOK = 0x8051F770
LIMIT = 3267424
src_text = open(SRC_S).read()
stock = open(APP, "rb").read()

CAVES = [(0x80A3C69C, 0x80A3D2A8), (0x80A68000, 0x80A693A4),
         (0x80A77878, 0x80A78858), (0x80A85E50, 0x80A86FD8)]
KS = [0, 2, 18, 19, 21, 23]


def assemble(k, cave):
    text = re.sub(r"    \.rept\s+12\n    addiu   \$zero, \$zero, 0\n    \.endr\n",
                  ("    .rept   %d\n    addiu   $zero, $zero, 0\n    .endr\n" % k) if k else "",
                  src_text)
    td = "/tmp/cs23_%x_%d" % (cave, k)
    os.makedirs(td, exist_ok=True)
    sp, op, bp = td + "/p.s", td + "/p.o", td + "/p.bin"
    open(sp, "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj", sp, "-o", op], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", op, bp], check=True)
    pay = open(bp, "rb").read()
    t = subprocess.run(["llvm-objdump", "-t", op], capture_output=True, text=True).stdout
    m = re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 _start\n", t)
    start = int(m.group(1), 16)
    app = bytearray(stock)
    off = cave - LOAD
    assert all(b == 0 for b in stock[off:off + len(pay)]), "cave not zero"
    app[off:off + len(pay)] = pay
    struct.pack_into("<II", app, PAINT_HOOK - LOAD, 0x08000000 | (((cave + start) >> 2) & 0x03FFFFFF), 0)
    return len(pay), bytes(app)


def work(arg):
    k, cave = arg
    n, app = assemble(k, cave)
    stream = s926fw.lz_compress(app, "zip2006.exe", "wine")
    return cave, k, n, len(stream), LIMIT - len(stream)


if __name__ == "__main__":
    jobs = [(k, c) for c, _ in CAVES for k in KS]
    with Pool(6) as p:
        for cave, k, n, s, m in sorted(p.map(work, jobs)):
            print("cave=%08x k=%2d payload=%4d stream=%7d margin=%+d" % (cave, k, n, s, m), flush=True)
