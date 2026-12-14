import sys, struct, hashlib, subprocess, re, os
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

ROOT  = "/home/ale/project/azamerica"
APP   = ROOT + "/work/v235_app.bin"
SRC   = ROOT + "/AZ_S926_V2.35_UP_20-01-2024.bin"
SRC_S = ROOT + "/s926_usbread16.s"
OUT   = ROOT + "/AZ_S926_V2.35_usbread16.bin"
LOAD  = 0x802B0000
CAVE  = 0x80A68000
CAVE_END = 0x80A693A4
PAINT_HOOK = 0x8051F770
ISR_HOOK   = 0x8075F838
LIMIT = 3267424
TMP = "/tmp/v16"

os.makedirs(TMP, exist_ok=True)
src_text = open(SRC_S).read()
stock = open(APP, "rb").read()


def build(k):
    text = re.sub(r"    \.rept\s+12\n    addiu   \$zero, \$zero, 0\n    \.endr\n",
                  ("    .rept   %d\n    addiu   $zero, $zero, 0\n    .endr\n" % k) if k else "",
                  src_text)
    sp = os.path.join(TMP, "p.s")
    op = os.path.join(TMP, "p.o")
    bp = os.path.join(TMP, "p.bin")
    open(sp, "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj", sp, "-o", op], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", op, bp], check=True)
    pay = open(bp, "rb").read()
    t = subprocess.run(["llvm-objdump", "-t", op], capture_output=True, text=True).stdout
    syms = {}
    for n in ("_start", "isr_entry", "thread_entry", "draw_status"):
        m = re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 " + n + r"\n", t)
        if not m:
            raise SystemExit("missing symbol " + n)
        syms[n] = int(m.group(1), 16)
    app = bytearray(stock)
    off = CAVE - LOAD
    assert CAVE + len(pay) <= CAVE_END, "payload %d does not fit cave" % len(pay)
    assert all(b == 0 for b in stock[off:CAVE_END - LOAD]), "cave not zero"
    app[off:off + len(pay)] = pay

    def jw(d):
        return 0x08000000 | ((d >> 2) & 0x03FFFFFF)

    struct.pack_into("<II", app, PAINT_HOOK - LOAD, jw(CAVE + syms["_start"]), 0)
    struct.pack_into("<II", app, ISR_HOOK - LOAD,   jw(CAVE + syms["isr_entry"]), 0)
    return pay, bytes(app), syms


print("sweeping LZ byte phase ...")
best = None
for k in range(0, 25):
    pay, app, syms = build(k)
    stream = s926fw.lz_compress(app, "zip2006.exe", "wine")
    margin = LIMIT - len(stream)
    print("k=%2d payload=%4d stream=%7d margin=%+d" % (k, len(pay), len(stream), margin), flush=True)
    if margin >= 0 and (best is None or margin > best[1]):
        best = (k, margin, pay, app, syms)

if best is None:
    raise SystemExit("no feasible byte phase")

k, margin, pay, app, syms = best
print("\nchosen k=%d margin=%d payload=%d" % (k, margin, len(pay)))
print("_start      blob+0x%03x -> 0x%08x" % (syms["_start"], CAVE + syms["_start"]))
print("isr_entry   blob+0x%03x -> 0x%08x" % (syms["isr_entry"], CAVE + syms["isr_entry"]))
print("thread_entry blob+0x%03x" % syms["thread_entry"])

img = s926fw.Image(SRC)
print("source parity stored %08x computed %08x stream %d" %
      (img.stored_parity, img.computed_parity, len(img.app_stream)))
out = s926fw.build_image(img, app, "zip2006.exe", "wine")
open(OUT, "wb").write(out)
print("wrote", OUT, len(out), hashlib.sha256(out).hexdigest())

n = sum(1 for a, b in zip(app, stock) if a != b)
print("differing app bytes:", n)
new = s926fw.Image(OUT)
print("new stream", len(new.app_stream), "limit", LIMIT,
      "headroom", LIMIT - len(new.app_stream))
print("parity stored %08x computed %08x" % (new.stored_parity, new.computed_parity))

# verify the patched app decompresses byte-exactly
dec = s926fw.lz_decompress(new.app_stream, "zip2006.exe", "wine")
assert dec == bytes(app), "round-trip mismatch"
print("round-trip: ok")

# SPI image
spi_out = ROOT + "/W25Q64FV_az_america_s926_USBREAD16.bin"
dump = bytearray(open(ROOT + "/W25Q64FV_az_america_s926.bin", "rb").read())
start = s926fw.FILE_BASE + s926fw.FILE_TO_FLASH
nbytes = new.next_region_off - s926fw.FILE_BASE
assert start + nbytes <= len(dump)
dump[start:start + nbytes] = new.data[s926fw.FILE_BASE:s926fw.FILE_BASE + nbytes]
open(spi_out, "wb").write(dump)
print("wrote", spi_out, len(dump), hashlib.sha256(dump).hexdigest())
