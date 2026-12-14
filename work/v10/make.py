import sys, struct, hashlib, subprocess, re
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

APP  = "/home/ale/project/azamerica/work/v235_app.bin"
SRC  = "/home/ale/project/azamerica/AZ_S926_V2.35_UP_20-01-2024.bin"
PAY  = "/home/ale/project/azamerica/s926_openwatch10.bin"
OUT  = "/home/ale/project/azamerica/AZ_S926_V2.35_openwatch10.bin"
LOAD = 0x802B0000
CAVE = 0x80A68000
CAVE_END = 0x80A693A4

PAINT_HOOK = 0x8051F770
OPEN_HOOK  = 0x80770538
STREAM_LIMIT = 3267424


def sym(name):
    t = subprocess.run(["llvm-objdump", "-t", PAY.replace(".bin", ".o")],
                       capture_output=True, text=True).stdout
    return int(re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 " + name + r"\n", t).group(1), 16)


app = bytearray(open(APP, "rb").read())
stock = bytes(app)
pay = open(PAY, "rb").read()
print("payload", len(pay), "bytes")
off = CAVE - LOAD
assert CAVE + len(pay) <= CAVE_END, "payload does not fit the cave"
assert all(b == 0 for b in app[off:CAVE_END - LOAD]), "cave not zero"


def u32(buf, addr):
    return struct.unpack_from("<I", buf, addr - LOAD)[0]


# the open() prologue this payload replays must be the stock one
assert u32(stock, OPEN_HOOK) == 0x27BDFFC8, "open prologue changed (addiu sp,-0x38)"
assert u32(stock, OPEN_HOOK + 4) == 0xAFA60040, "open prologue changed (sw $6,0x40(sp))"

app[off:off + len(pay)] = pay


def jword(dest):
    return 0x08000000 | ((dest >> 2) & 0x03FFFFFF)


def hook(addr, dest):
    o = addr - LOAD
    struct.pack_into("<II", app, o, jword(dest), 0)


hook(OPEN_HOOK, CAVE + sym("_start"))
hook(PAINT_HOOK, CAVE + sym("paint_entry"))
print("_start      blob+0x%03x -> 0x%08x" % (sym("_start"), CAVE + sym("_start")))
print("paint_entry blob+0x%03x -> 0x%08x" % (sym("paint_entry"), CAVE + sym("paint_entry")))
print("hooked 0x%08x, 0x%08x" % (OPEN_HOOK, PAINT_HOOK))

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
