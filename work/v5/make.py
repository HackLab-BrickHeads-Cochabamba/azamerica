import sys, struct, hashlib
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

APP  = "/home/ale/project/azamerica/work/v235_app.bin"
SRC  = "/home/ale/project/azamerica/AZ_S926_V2.35_UP_20-01-2024.bin"
PAY  = "/home/ale/project/azamerica/s926_usbread5.bin"
OUT  = "/home/ale/project/azamerica/AZ_S926_V2.35_usbread5.bin"
LOAD = 0x802B0000
CAVE = 0x80A68000
CAVE_END = 0x80A693A4
PAINT_HOOK = 0x8051F770
PAINT_DEST = CAVE
ISR_HOOK  = 0x8075F838
import subprocess, re
_t = subprocess.run(["llvm-objdump", "-t", PAY.replace(".bin", ".o")], capture_output=True, text=True).stdout
ISR_OFF = int(re.search(r"([0-9a-f]{8}) l\s+\.text\s+00000000 isr_entry", _t).group(1), 16)
ISR_DEST  = CAVE + ISR_OFF
print("isr_entry at blob+0x%x -> 0x%08x" % (ISR_OFF, ISR_DEST))

STREAM_LIMIT = 3267424

app = bytearray(open(APP, "rb").read())
stock = bytes(app)
pay = open(PAY, "rb").read()
print("payload", len(pay), "bytes")
off = CAVE - LOAD
blob_end = CAVE + len(pay)
assert blob_end <= CAVE_END, "payload does not fit the cave"
assert all(b == 0 for b in app[off:CAVE_END - LOAD]), "cave not zero"
app[off:off + len(pay)] = pay

def jword(dest):
    return 0x08000000 | ((dest >> 2) & 0x03FFFFFF)

for hook, dest in ((PAINT_HOOK, PAINT_DEST), (ISR_HOOK, ISR_DEST)):
    o = hook - LOAD
    assert app[o+4:o+8] == stock[o+4:o+8], "delay slot is not stock"
    struct.pack_into("<II", app, o, jword(dest), 0)

img = s926fw.Image(SRC)
print("source: parity stored %08x computed %08x stream %d" %
      (img.stored_parity, img.computed_parity, len(img.app_stream)))
out = s926fw.build_image(img, bytes(app), "zip2006.exe", "wine")
open(OUT, "wb").write(out)
print("wrote", OUT, len(out), hashlib.sha256(out).hexdigest())
n = sum(1 for a, b in zip(app, stock) if a != b)
print("differing app bytes:", n)
new = s926fw.Image(OUT)
print("new stream", len(new.app_stream), "limit", STREAM_LIMIT,
      "headroom", STREAM_LIMIT - len(new.app_stream))
print("parity stored %08x computed %08x" % (new.stored_parity, new.computed_parity))
