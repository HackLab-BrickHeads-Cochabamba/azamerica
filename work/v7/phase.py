import sys, subprocess, struct
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

APP = "/home/ale/project/azamerica/work/v235_app.bin"
SRC = "/home/ale/project/azamerica/AZ_S926_V2.35_UP_20-01-2024.bin"
LOAD = 0x802B0000
CAVE = 0x80A68000
CAVE_END = 0x80A693A4
LIMIT = 3267424
PAINT_HOOK = 0x8051F770
ISR_HOOK = 0x8075F838

src = open("/home/ale/project/azamerica/s926_usbread7.s").read()
SHIM = "    .rept   12\n    addiu   $zero, $zero, 0\n    .endr\n"
assert SHIM in src, "no-op shim not found"
nop = "    addiu   $zero, $zero, 0\n"
stock = open(APP, "rb").read()


def jw(d):
    return 0x08000000 | ((d >> 2) & 0x03FFFFFF)


def build(k):
    text = src.replace(SHIM, ("    .rept   %d\n    addiu   $zero, $zero, 0\n    .endr\n" % k) if k else "")
    open("/tmp/p7.s", "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj",
                    "/tmp/p7.s", "-o", "/tmp/p7.o"], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text",
                    "/tmp/p7.o", "/tmp/p7.bin"], check=True)
    pay = open("/tmp/p7.bin", "rb").read()
    t = subprocess.run(["llvm-objdump", "-t", "/tmp/p7.o"], capture_output=True, text=True).stdout
    import re
    syms = {n: int(re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 " + n + r"\n", t).group(1), 16)
            for n in ("_start", "isr_entry")}
    app = bytearray(stock)
    off = CAVE - LOAD
    app[off:off + len(pay)] = pay
    struct.pack_into("<II", app, PAINT_HOOK - LOAD, jw(CAVE + syms["_start"]), 0)
    struct.pack_into("<II", app, ISR_HOOK - LOAD, jw(CAVE + syms["isr_entry"]), 0)
    return pay, bytes(app)


best = None
for k in range(0, 25):
    pay, app = build(k)
    s = s926fw.lz_compress(app, "zip2006.exe", "wine")
    m = LIMIT - len(s)
    print("k=%2d payload=%4d stream=%7d margin=%+d" % (k, len(pay), len(s), m), flush=True)
    if m >= 0 and (best is None or m > best[1]):
        best = (k, m)
print("best", best)
