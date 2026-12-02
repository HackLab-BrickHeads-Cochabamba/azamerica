#!/usr/bin/env python3
"""Decode the UART log captured from AZ_S926_V2.35_fbprobe.bin.

The probe prints on the first OSD text draw (which only happens on menu
pages that draw text - Antenna Setting, USALS, Patch Menu, Priority List):

    FBPROBE
    R000: 00000000 00000000 00000000 00000000      <- 0xBE180000..0xBE1801FC
    ...  (32 lines, four words each, offsets implied by order)
    SF <handle> <object> <pixel base>
    S000: ...                                      <- first 32 surface words
    ...  (8 lines)
    PB <pixel base>                                <- bars painted once
    FBEND

This script rebuilds the address map, flags every word that looks like a RAM
address (candidate OSD plane base / buffer pointer), and decodes the surface
fields the app's own renderer uses.

usage: fbprobe_decode.py serial_out.txt
"""
import re
import sys

DISPLAY_BASE = 0xBE180000
SURFACE_FIELDS = {
    0x00: "vtable/type?",
    0x04: "",
    0x08: "handle",
    0x0C: "",
    0x10: "device/owner",
    0x14: "lock id",
    0x18: "",
    0x1C: "",
    0x20: "",
    0x24: "",
    0x28: "",
    0x2C: "",
    0x30: "",
    0x34: "",
    0x38: "",
    0x3C: "",
    0x40: "",
    0x44: "",
    0x48: "",
    0x4C: "width  (halfword)",
    0x4E: "height (halfword)",
    0x50: "pixel format index (0..13)",
    0x54: "",
    0x58: "",
    0x5C: "palette / second buffer",
    0x60: "pixel buffer base",
    0x64: "",
    0x68: "",
    0x6C: "",
    0x70: "",
    0x74: "",
    0x78: "",
    0x7C: "format class?",
}


def looks_like_ram(v):
    if v & 3:
        return False
    return (0x00001000 <= v < 0x10000000) or (0x80000000 <= v < 0x90000000)


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    words = {}
    surface = {}
    sf = None
    pb = None
    saw_end = False

    for line in open(sys.argv[1], "r", errors="replace"):
        line = line.strip()
        m = re.match(r"^R([0-9a-fA-F]{3}):\s+((?:[0-9a-fA-F]{8}\s*)+)$", line)
        if m:
            off = int(m.group(1), 16)
            for i, w in enumerate(m.group(2).split()):
                words[off + 4 * i] = int(w, 16)
            continue
        m = re.match(r"^SF\s+([0-9a-fA-F]{8})\s+([0-9a-fA-F]{8})\s+([0-9a-fA-F]{8})$", line)
        if m:
            sf = tuple(int(x, 16) for x in m.groups())
            continue
        m = re.match(r"^S([0-9a-fA-F]{3}):\s+((?:[0-9a-fA-F]{8}\s*)+)$", line)
        if m:
            off = int(m.group(1), 16)
            for i, w in enumerate(m.group(2).split()):
                surface[off + 4 * i] = int(w, 16)
            continue
        m = re.match(r"^PB\s+([0-9a-fA-F]{8})$", line)
        if m:
            pb = int(m.group(1), 16)
            continue
        if line == "FBEND":
            saw_end = True
        if line == "SF BAD":
            print("surface handle was not a plausible physical pointer")

    print("display engine 0xBE180000")
    cands = []
    for off in sorted(words):
        v = words[off]
        tag = ""
        if looks_like_ram(v):
            tag = "   <- likely RAM pointer" if v & 0xFFF == 0 and v >= 0x100000 \
                else "   <- candidate RAM pointer"
            cands.append((off, v))
        print("  +%03X = %08x%s" % (off, v, tag))

    print("\ncandidate plane/buffer pointers")
    if not cands:
        print("  none: the OSD plane may be fed by a register pair or the block")
        print("  may start at a different offset; widen the scan next build.")
    for off, v in cands:
        print("  reg +%03X = %08x" % (off, v))

    if sf:
        handle, obj, base = sf
        print("\nsurface")
        print("  handle   %08x" % handle)
        print("  object   %08x" % obj)
        print("  buffer   %08x" % base)
        if surface:
            wide = {}
            for off in sorted(surface):
                wide[off] = surface[off]
                if off in (0x4C, 0x4E):
                    wide[off + 2] = surface[off] >> 16
            for off in sorted(wide):
                name = SURFACE_FIELDS.get(off, "")
                v = wide[off]
                if off in (0x4C, 0x4E):
                    v &= 0xFFFF
                print("  +%02X = %08x  %s" % (off, v, name))
    else:
        print("\nno SF line: the surface lookup did not run")

    print("\npainted  %s" % ("%08x" % pb if pb else "not reported"))
    if not saw_end:
        print("warning: no FBEND, the dump is truncated (raise the capture "
              "or slow the console down)")

    if words:
        print("\n%d of 128 display words captured" % len(words))
    else:
        print("\nno probe output in this log at all.")
        print("The hook is 0x8064F0A8, an OSD text call whose 21 call sites are")
        print("all in the menu renderer.  Open one of the pages that draws")
        print("text - Antenna Setting, USALS Setup, Patch Menu, Priority List -")
        print("while capturing; the plain TV picture draws none.")


if __name__ == "__main__":
    main()
