#!/usr/bin/env python3
"""v24 offline check: run paint_titlepic() in Unicorn against a Python render.

The reference is written from the picture data only: columns of posts (this
WAD uses 4-byte post headers), x = 9*sx/4, y = 72*sy/25, BGRA word
A<<24|R<<16|G<<8|B.  The assembly walks the same picture with incremental
carries, so matching word for word proves those carries.
"""
import os, re, struct, subprocess, sys

ROOT = "/home/ale/project/azamerica"
SRC = ROOT + "/s926_wadframe24.s"
TMP = "/tmp/v24test"
CAVE = 0x80A67724
BUF = 0x80200000
LUMP = 0x80100000
PAL = 0x803B0000
SP = 0x800F0000
RET = 0x80000200
W, H = 720, 576

os.makedirs(TMP, exist_ok=True)


def assemble():
    text = open(SRC).read()
    text = re.sub(r"    \.rept\s+12\n    addiu   \$zero, \$zero, 0\n    \.endr\n", "", text)
    sp, op, bp = TMP + "/p.s", TMP + "/p.o", TMP + "/p.bin"
    open(sp, "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj", sp, "-o", op], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", op, bp], check=True)
    t = subprocess.run(["llvm-objdump", "-t", op], capture_output=True, text=True).stdout
    syms = {}
    for n in ("paint_titlepic", "_start"):
        m = re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 " + n + r"\n", t)
        if not m:
            sys.exit("missing symbol " + n)
        syms[n] = int(m.group(1), 16)
    return open(bp, "rb").read(), syms


def wad_lumps(path):
    data = open(path, "rb").read()
    magic, num, infotab = struct.unpack_from("<4sii", data, 0)
    assert magic == b"IWAD"
    lumps = {}
    for i in range(num):
        filepos, lsize, name = struct.unpack_from("<ii8s", data, infotab + 16 * i)
        lumps[name.rstrip(b"\0").decode()] = (filepos, lsize)
    return data, lumps


def reference(pal):
    """Render TITLEPIC by the spec, straight from the WAD bytes."""
    data, lumps = wad_lumps(ROOT + "/DOOM.WAD")
    off, lsize = lumps["TITLEPIC"]
    lump = data[off:off + lsize]
    img = [0] * (W * H)
    w, h, left, top = struct.unpack_from("<hhhh", lump, 0)
    assert (w, h, left, top) == (320, 200, 0, 0), (w, h, left, top)
    for sx in range(w):
        colofs = struct.unpack_from("<i", lump, 8 + 4 * sx)[0]
        p = colofs
        while lump[p] != 0xFF:
            # this WAD's posts carry 4-byte headers: topdelta, length, 2 pad
            topdelta, length = lump[p], lump[p + 1]
            assert topdelta + length <= h, (sx, topdelta, length)
            for i in range(length):
                idx = lump[p + 4 + i]
                r, g, b = pal[3 * idx], pal[3 * idx + 1], pal[3 * idx + 2]
                word = (0xFF << 24) | (r << 16) | (g << 8) | b
                for y in range(72 * (topdelta + i) // 25, 72 * (topdelta + i + 1) // 25):
                    row = y * W
                    for x in range(9 * sx // 4, 9 * (sx + 1) // 4):
                        img[row + x] = word
            p += 4 + length
    return img, (w, h)


def emulated():
    from unicorn import Uc, UC_ARCH_MIPS, UC_MODE_MIPS32, UC_MODE_LITTLE_ENDIAN, UC_HOOK_CODE
    from unicorn.mips_const import (UC_MIPS_REG_PC, UC_MIPS_REG_SP, UC_MIPS_REG_A0,
                                    UC_MIPS_REG_A1, UC_MIPS_REG_A2, UC_MIPS_REG_RA)

    pay, syms = assemble()
    data, lumps = wad_lumps(ROOT + "/DOOM.WAD")
    lump_off, lump_len = lumps["TITLEPIC"]
    pal_off, _ = lumps["PLAYPAL"]
    pal = data[pal_off:pal_off + 768]

    uc = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 | UC_MODE_LITTLE_ENDIAN)
    # unicorn resolves kseg0 (0x8...) through its physical alias, so regions are
    # mapped at the physical address; blat/mem writes use the same alias.
    for addr, rsz in ((0x80000000, 0x1000),    # return sentinel
                      (0x80A60000, 0x10000),   # cave / code
                      (0x800E0000, 0x20000),   # stack
                      (0x80100000, 0x20000),   # TITLEPIC lump
                      (0x80200000, 0x1A0000),  # surface buffer
                      (0x803B0000, 0x1000)):   # palette
        uc.mem_map(addr & 0x1FFFFFFF, rsz)

    P = lambda a: a & 0x1FFFFFFF
    uc.mem_write(P(CAVE), pay)
    uc.mem_write(P(LUMP), data[lump_off:lump_off + lump_len])
    uc.mem_write(P(PAL), pal)
    uc.mem_write(P(SP - 0x1000), b"\x00" * 0x1000)
    uc.mem_write(P(RET), b"\x00" * 4)
    assert bytes(uc.mem_read(P(LUMP), lump_len)) == data[lump_off:lump_off + lump_len]

    for reg, val in ((UC_MIPS_REG_A0, BUF), (UC_MIPS_REG_A1, LUMP),
                     (UC_MIPS_REG_A2, PAL), (UC_MIPS_REG_SP, SP),
                     (UC_MIPS_REG_RA, RET)):
        uc.reg_write(reg, val)
    start = CAVE + syms["paint_titlepic"]
    uc.reg_write(UC_MIPS_REG_PC, start)

    last = {"pc": start}

    def hook(uc, addr, size, _):
        last["pc"] = addr

    uc.hook_add(UC_HOOK_CODE, hook)
    try:
        uc.emu_start(start, RET, count=2_000_000_000)
    except Exception as exc:
        sys.exit("emulation stopped at pc 0x%08x: %s" % (last["pc"], exc))
    if last["pc"] != RET and uc.reg_read(UC_MIPS_REG_PC) != RET:
        sys.exit("emulation did not return to the sentinel (last pc 0x%08x)" % last["pc"])
    raw = uc.mem_read(P(BUF), W * H * 4)
    return list(struct.unpack("<%dI" % (W * H), raw))


def write_png(path, w, h, words):
    import zlib
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for v in words[y * w:(y + 1) * w]:
            raw += bytes((v >> 16 & 0xFF, v >> 8 & 0xFF, v & 0xFF))

    def chunk(tag, body):
        return (struct.pack(">I", len(body)) + tag + body +
                struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF))

    out = (b"\x89PNG\r\n\x1a\n" +
           chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) +
           chunk(b"IDAT", zlib.compress(bytes(raw), 9)) +
           chunk(b"IEND", b""))
    open(path, "wb").write(out)
    print("wrote %s (%d bytes)" % (path, len(out)))


def main():
    data, lumps = wad_lumps(ROOT + "/DOOM.WAD")
    pal_off, _ = lumps["PLAYPAL"]
    pal = data[pal_off:pal_off + 768]
    ref, (w, h) = reference(pal)
    got = emulated()
    print("reference %dx%d, emulated %d words" % (w, h, len(got)))
    diffs = [i for i in range(len(ref)) if ref[i] != got[i]]
    print("identical words %d / %d, differences %d" %
          (len(ref) - len(diffs), len(ref), len(diffs)))
    for i in diffs[:6]:
        print("  x=%d y=%d ref %08x got %08x" % (i % W, i // W, ref[i], got[i]))
    for name, img in (("reference", ref), ("emulated", got)):
        nz = sum(1 for v in img if v != 0xFF000000)
        print("  %s: %d px painted (%.1f%%), %d black" %
              (name, nz, 100.0 * nz / len(img), len(img) - nz))
    write_png(ROOT + "/work/preview_v24.png", W, H, got)
    if diffs:
        sys.exit("paint_titlepic does not match the reference")
    print("paint_titlepic matches the reference exactly")


main()
