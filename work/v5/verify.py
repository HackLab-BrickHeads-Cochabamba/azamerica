import sys, struct, subprocess, tempfile, os
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

OUT  = "/home/ale/project/azamerica/AZ_S926_V2.35_usbread5.bin"
PAY  = "/home/ale/project/azamerica/s926_usbread5.bin"
STOCK_APP = "/home/ale/project/azamerica/work/v235_app.bin"
LOAD = 0x802B0000
CAVE = 0x80A68000
CAVE_END = 0x80A693A4
PAINT_HOOK = 0x8051F770
ISR_HOOK = 0x8075F838
ISR_DEST = CAVE + 0x4A8

pay = open(PAY, "rb").read()
stock = open(STOCK_APP, "rb").read()
img = s926fw.Image(OUT)
app = s926fw.lz_decompress(img.app_stream, "zip2006.exe", "wine")
print("app", len(app), "stock", len(stock))

def u32(addr):
    return struct.unpack_from("<I", app, addr - LOAD)[0]

for hook, dest in ((PAINT_HOOK, CAVE), (ISR_HOOK, ISR_DEST)):
    w = u32(hook)
    print("hook 0x%08x = %08x (j 0x%08x)" % (hook, w, 0x08000000 | (w & 0x03ffffff)))
    assert w == 0x08000000 | ((dest >> 2) & 0x03ffffff), "hook word wrong"
    o = hook - LOAD
    assert app[o+4:o+8] == b"\x00\x00\x00\x00", "delay slot not nop"

off = CAVE - LOAD
assert app[off:off+len(pay)] == pay, "payload not byte-exact at the cave"
print("payload byte-exact at 0x%08x, %d bytes, ends 0x%08x" % (CAVE, len(pay), CAVE+len(pay)))
assert all(b == 0 for b in app[off+len(pay):CAVE_END-LOAD]), "cave tail not zero"
print("cave zero to 0x%08x" % CAVE_END)

diff = [i for i, (a, b) in enumerate(zip(app, stock)) if a != b]
print("differing bytes", len(diff), "first 0x%x last 0x%x" % (diff[0], diff[-1]))
allowed = set()
for hook in (PAINT_HOOK, ISR_HOOK):
    for k in range(8):
        allowed.add(hook - LOAD + k)
allowed |= set(range(off, off + len(pay)))
bad = [i for i in diff if i not in allowed]
assert not bad, "unexpected differing bytes at %s" % bad[:8]

# absolute j / jal inside the payload must target firmware, not payload code
lo, hi = CAVE, CAVE + len(pay)
for i in range(0, len(pay) - 3, 4):
    w = struct.unpack_from("<I", pay, i)[0]
    op = w >> 26
    if op in (2, 3):
        target = 0x80000000 | ((w & 0x03ffffff) << 2)
        print("  blob+0x%03x %s 0x%08x" % (i, "j" if op == 2 else "jal", target))
        assert not (lo <= target < hi), "absolute branch into payload at 0x%x" % i

print("OK")
