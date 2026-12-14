import sys, struct
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

OUT  = "/home/ale/project/azamerica/AZ_S926_V2.35_usbread6.bin"
PAY  = "/home/ale/project/azamerica/s926_usbread6.bin"
STOCK_APP = "/home/ale/project/azamerica/work/v235_app.bin"
LOAD = 0x802B0000
CAVE = 0x80A68000
CAVE_END = 0x80A693A4
PAINT_HOOK = 0x8051F770
ISR_HOOK = 0x8075F838
DELAY_HOOK = 0x8080B0AC

import subprocess, re
_y = subprocess.run(["llvm-objdump", "-t", PAY.replace(".bin", ".o")],
                   capture_output=True, text=True).stdout
def sym(n):
    return int(re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 " + n + r"\n", _y).group(1), 16)

pay = open(PAY, "rb").read()
stock = open(STOCK_APP, "rb").read()
img = s926fw.Image(OUT)
app = s926fw.lz_decompress(img.app_stream, "zip2006.exe", "wine")
print("app", len(app), "stock", len(stock))


def u32(buf, addr):
    return struct.unpack_from("<I", buf, addr - LOAD)[0]


def jw(d):
    return 0x08000000 | ((d >> 2) & 0x03FFFFFF)


for hook, name in ((PAINT_HOOK, "_start"), (ISR_HOOK, "isr_entry"), (DELAY_HOOK, "delay_entry")):
    dest = CAVE + sym(name)
    w = u32(app, hook)
    print("hook 0x%08x = %08x (j 0x%08x)" % (hook, w, 0x08000000 | (w & 0x03ffffff)))
    assert w == jw(dest), "hook word wrong at 0x%08x" % hook

# paint and ISR are hooked with a nop delay slot; the payload replays there.
for hook in (PAINT_HOOK, ISR_HOOK):
    assert u32(app, hook + 4) == 0, "delay slot at 0x%08x is not nop" % (hook + 4)

# the delay-task hook takes two words; the payload replays both of them and
# resumes at 0x8080B0B4, which must still be stock code.
assert u32(stock, DELAY_HOOK) == 0x27A50010, "0x8080B0AC is not addiu $5,$sp,0x10 (%08x)" % u32(stock, DELAY_HOOK)
assert u32(stock, DELAY_HOOK + 4) == 0x24060001, "0x8080B0B0 is not addiu $6,$zero,1"
assert u32(app, DELAY_HOOK + 8) == u32(stock, DELAY_HOOK + 8), "0x8080B0B4 changed"
print("delay hook: replays 27a50010 / 24060001, resumes at 0x%08x" % (DELAY_HOOK + 8))

off = CAVE - LOAD
assert app[off:off + len(pay)] == pay, "payload not byte-exact at the cave"
print("payload byte-exact at 0x%08x, %d bytes, ends 0x%08x" % (CAVE, len(pay), CAVE + len(pay)))
assert all(b == 0 for b in app[off + len(pay):CAVE_END - LOAD]), "cave tail not zero"

diff = [i for i, (a, b) in enumerate(zip(app, stock)) if a != b]
print("differing bytes", len(diff))
allowed = set()
for hook in (PAINT_HOOK, ISR_HOOK, DELAY_HOOK):
    for k in range(8):
        allowed.add(hook - LOAD + k)
allowed |= set(range(off, off + len(pay)))
bad = [i for i in diff if i not in allowed]
assert not bad, "unexpected differing bytes at %s" % bad[:8]

lo, hi = CAVE, CAVE + len(pay)
for i in range(0, len(pay) - 3, 4):
    w = struct.unpack_from("<I", pay, i)[0]
    op = w >> 26
    if op in (2, 3):
        target = 0x80000000 | ((w & 0x03ffffff) << 2)
        print("  blob+0x%03x %s 0x%08x" % (i, "j" if op == 2 else "jal", target))
        assert not (lo <= target < hi), "absolute branch into payload at 0x%x" % i

print("stream", len(img.app_stream), "limit", 3267424, "margin", 3267424 - len(img.app_stream))
print("OK")
