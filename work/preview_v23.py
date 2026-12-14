#!/usr/bin/env python3
"""Render what v23 should paint on the S926: Doom's 16x16 PLAYPAL grid.

paint_grid() fills 256 blocks of 45x36 px at
    buf + by*0x19500 + bx*180, row stride 2880, index = by*16 + bx,
word = A<<24 | R<<16 | G<<8 | B with the palette read straight from
DOOM.WAD, so the PNG below is the exact frame the box should show.
"""
import struct, zlib, sys, os

WAD = "DOOM.WAD"
OUT = "work/preview_v23.png"
W, H = 720, 576
BLK_W, BLK_H = 45, 36
PITCH = W * 4


def wad_palette(path):
    data = open(path, "rb").read()
    magic, numlumps, infotableofs = struct.unpack_from("<4sii", data, 0)
    if magic not in (b"IWAD", b"PWAD"):
        sys.exit("not a WAD: %r" % magic)
    assert infotableofs + 16 * numlumps <= len(data)
    paloff = None
    for i in range(numlumps):
        filepos, size, name = struct.unpack_from("<ii8s", data, infotableofs + 16 * i)
        if name.rstrip(b"\0") == b"PLAYPAL":
            paloff, palsize = filepos, size
            break
    if paloff is None:
        sys.exit("no PLAYPAL")
    pal = data[paloff:paloff + 768]
    # the payload publishes this checksum; it proves the bytes are the WAD's
    x = 0
    for i in range(192):
        x ^= struct.unpack_from("<I", pal, 4 * i)[0]
    print("numlumps  0x%05X" % numlumps)
    print("infotab   0x%06X" % infotableofs)
    print("paloff    0x%05X" % paloff)
    print("palsize   %d" % palsize)
    print("palxor    0x%08X  %s" % (x, "OK" if x == 0x54773F34 else "MISMATCH"))
    assert palsize == 768 or palsize >= 768
    return pal


def png(path, w, h, rgb):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        raw += rgb[y * w * 3:(y + 1) * w * 3]

    def chunk(tag, body):
        return (struct.pack(">I", len(body)) + tag + body +
                struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF))

    out = b"\x89PNG\r\n\x1a\n"
    out += chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
    out += chunk(b"IDAT", zlib.compress(bytes(raw), 9))
    out += chunk(b"IEND", b"")
    open(path, "wb").write(out)


def main():
    pal = wad_palette(WAD)
    img = bytearray(W * H * 3)
    for idx in range(256):
        by, bx = idx >> 4, idx & 15
        r, g, b = pal[3 * idx], pal[3 * idx + 1], pal[3 * idx + 2]
        x0, y0 = bx * BLK_W, by * BLK_H
        for y in range(y0, y0 + BLK_H):
            if y >= H:
                break
            row = (y * W + x0) * 3
            img[row:row + BLK_W * 3] = bytes((r, g, b)) * BLK_W
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    png(OUT, W, H, img)
    print("wrote %s (%d bytes)" % (OUT, os.path.getsize(OUT)))
    for idx in (0, 1, 2, 15, 16, 31, 128, 254, 255):
        r, g, b = pal[3 * idx], pal[3 * idx + 1], pal[3 * idx + 2]
        print("  idx %3d  #%02X%02X%02X" % (idx, r, g, b))


main()
