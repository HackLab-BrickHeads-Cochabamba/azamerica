import sys, os, re, struct, subprocess
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw
from multiprocessing import Pool

ROOT = "/home/ale/project/azamerica"
APP = ROOT + "/work/v235_app.bin"
SRC_S = ROOT + "/s926_wadframe24.s"
LOAD = 0x802B0000
PAINT_HOOK = 0x8051F770
LIMIT = 3267424
# proven zero runs in the app image: (start, length)
CAVES = [(0x80A3C69C, 3084), (0x80A67724, 7296), (0x80A77876, 4066), (0x80A85E50, 4488)]
src_text = open(SRC_S).read()
stock = open(APP, "rb").read()


def assemble(k, cave):
    text = re.sub(r"    \.rept\s+12\n    addiu   \$zero, \$zero, 0\n    \.endr\n",
                  ("    .rept   %d\n    addiu   $zero, $zero, 0\n    .endr\n" % k) if k else "",
                  src_text)
    td = "/tmp/sw2_%x_%d" % (cave, k)
    os.makedirs(td, exist_ok=True)
    sp, op, bp = td + "/p.s", td + "/p.o", td + "/p.bin"
    open(sp, "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj", sp, "-o", op], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", op, bp], check=True)
    pay = open(bp, "rb").read()
    t = subprocess.run(["llvm-objdump", "-t", op], capture_output=True, text=True).stdout
    start = int(re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 _start\n", t).group(1), 16)
    app = bytearray(stock)
    off = cave - LOAD
    app[off:off + len(pay)] = pay
    struct.pack_into("<II", app, PAINT_HOOK - LOAD, 0x08000000 | (((cave + start) >> 2) & 0x03FFFFFF), 0)
    return cave, k, len(pay), bytes(app)


def work(args):
    cave, k = args
    cave, k, n, app = assemble(k, cave)
    stream = s926fw.lz_compress(app, "zip2006.exe", "wine")
    return cave, k, n, len(stream), LIMIT - len(stream)


if __name__ == "__main__":
    jobs = [(c, k) for c, n in CAVES for k in range(25)]
    best = None
    best_any = None
    with Pool(8) as p:
        for cave, k, n, s, m in p.imap_unordered(work, jobs):
            if m >= 0 and (best is None or m > best[4]):
                best = (cave, k, n, s, m)
                print("FITS cave=0x%08x k=%2d payload=%d stream=%d margin=%+d" % best, flush=True)
            if best_any is None or m > best_any[4]:
                best_any = (cave, k, n, s, m)
                print("  best so far 0x%08x k=%2d margin=%+d" % (cave, k, m), flush=True)
    print("best:", "none" if best is None else "cave=0x%08x k=%d payload=%d stream=%d margin=%+d" % best)
    print("best any:", "cave=0x%08x k=%d margin=%+d" % best_any[:2] + (best_any[4],))
