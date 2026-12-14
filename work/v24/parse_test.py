#!/usr/bin/env python3
"""v24 offline check: run just the TITLEPIC directory search (find_tit).

Enters at find_tit with the registers the parse leaves behind (s1 numlumps,
s3 infotableofs, s4 file size, s5 WAD buffer), stops at the sync call, and
checks that titptr was published with fbuf + TITLEPIC filepos.
"""
import os, re, struct, subprocess, sys

ROOT = "/home/ale/project/azamerica"
SRC = ROOT + "/s926_wadframe24.s"
TMP = "/tmp/v24parse"
CAVE = 0x80A67724
WADBUF = 0x81000000
SP = 0x800F0000
RET = 0x80000200

os.makedirs(TMP, exist_ok=True)


def assemble():
    text = re.sub(r"    \.rept\s+12\n    addiu   \$zero, \$zero, 0\n    \.endr\n", "", open(SRC).read())
    sp, op, bp = TMP + "/p.s", TMP + "/p.o", TMP + "/p.bin"
    open(sp, "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj", sp, "-o", op], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", op, bp], check=True)
    t = subprocess.run(["llvm-objdump", "-t", op], capture_output=True, text=True).stdout
    syms = {}
    for n in ("find_tit", "sync", "base", "titptr"):
        m = re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 " + n + r"\n", t)
        if not m:
            sys.exit("missing symbol " + n)
        syms[n] = int(m.group(1), 16)
    return open(bp, "rb").read(), syms


def main():
    from unicorn import Uc, UC_ARCH_MIPS, UC_MODE_MIPS32, UC_MODE_LITTLE_ENDIAN, UC_HOOK_CODE
    import unicorn.mips_const as m

    data = open(ROOT + "/DOOM.WAD", "rb").read()
    magic, num, infotab = struct.unpack_from("<4sii", data, 0)
    assert magic == b"IWAD" and len(data) == 0xAA4920
    titlepos = None
    for i in range(num):
        fp, sz, name = struct.unpack_from("<ii8s", data, infotab + 16 * i)
        if name.rstrip(b"\0") == b"TITLEPIC":
            titlepos = fp
            break
    assert titlepos == 0x4BBB70, hex(titlepos)

    pay, syms = assemble()
    uc = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 | UC_MODE_LITTLE_ENDIAN)
    for addr, rsz in ((0x80000000, 0x1000),    # sentinel
                      (0x80A60000, 0x10000),   # code + state
                      (0x800E0000, 0x20000),   # stack
                      (0x81000000, 0xC00000)):  # WAD (11.16 MB)
        uc.mem_map(addr & 0x1FFFFFFF, rsz)
    P = lambda a: a & 0x1FFFFFFF
    uc.mem_write(P(CAVE), pay)
    uc.mem_write(P(WADBUF), data)
    uc.mem_write(P(SP - 0x1000), b"\x00" * 0x1000)

    for reg, val in ((m.UC_MIPS_REG_SP, SP), (m.UC_MIPS_REG_RA, RET),
                     (m.UC_MIPS_REG_S0, CAVE + syms["base"]),
                     (m.UC_MIPS_REG_S1, num), (m.UC_MIPS_REG_S3, infotab),
                     (m.UC_MIPS_REG_S4, len(data)), (m.UC_MIPS_REG_S5, WADBUF)):
        uc.reg_write(reg, val)

    # find_tit expects the loop setup just above it: titptr=0, t1=fbuf+infotab, t0=numl
    start = CAVE + syms["find_tit"] - 0x10
    stop = CAVE + syms["sync"]
    uc.reg_write(m.UC_MIPS_REG_PC, start)
    uc.emu_start(start, stop, count=50_000_000)
    pc = uc.reg_read(m.UC_MIPS_REG_PC)
    if pc != stop:
        sys.exit("did not reach the sync call (pc 0x%08x, want 0x%08x)" % (pc, stop))

    s0 = uc.reg_read(m.UC_MIPS_REG_S0)
    stored = struct.unpack("<I", bytes(uc.mem_read(P(s0 + syms["titptr"] - syms["base"]), 4)))[0]
    want = WADBUF + titlepos
    print("titptr stored 0x%08x, expected 0x%08x: %s" %
          (stored, want, "OK" if stored == want else "MISMATCH"))
    if stored != want:
        sys.exit(1)
    print("find_tit accepts TITLEPIC (lump 601) and rejects nothing it should keep")


main()
