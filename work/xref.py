#!/usr/bin/env python3
"""Find references to an absolute address in work/v235_app.bin.

Scans for `lui rt, hi` followed within a few instructions by
`addiu/ori rd, rt, lo` (rd may differ from rt), then for pairs that
produce the requested address, prints the instruction site.

usage: xref.py 0x8090c4d0 [--hexdump]
"""
import struct
import sys
from capstone import Cs, CS_ARCH_MIPS, CS_MODE_MIPS32, CS_MODE_LITTLE_ENDIAN

BASE = 0x802B0000
IMG = 'work/v235_app.bin'


def load():
    data = open(IMG, 'rb').read()
    return data, struct.unpack_from('<%dI' % (len(data) // 4), data)


def main():
    target = int(sys.argv[1], 0)
    data, words = load()
    md = Cs(CS_ARCH_MIPS, CS_MODE_MIPS32 + CS_MODE_LITTLE_ENDIAN)
    md.detail = False

    # lui reg, hi  (insn 0x3c000000 mask 0xffe00000, rt = bits 16..20)
    hits = []
    n = len(words)
    for i in range(n):
        w = words[i]
        if (w & 0xffff0000) == 0x3c000000 or (w & 0xffe00000) == 0x3c000000:  # lui
            rt = (w >> 16) & 0x1f
            hi = w & 0xffff
            for j in range(1, 4):
                if i + j >= n:
                    break
                w2 = words[i + j]
                op = (w2 >> 26) & 0x3f
                rs = (w2 >> 21) & 0x1f
                if rs != rt:
                    continue
                if op == 0x09:                       # addiu
                    lo = w2 & 0xffff
                    if lo & 0x8000:
                        lo -= 0x10000
                    addr = (hi << 16) + lo
                elif op == 0x0d:                     # ori
                    lo = w2 & 0xffff
                    addr = (hi << 16) | lo
                else:
                    continue
                if addr == target:
                    hits.append((BASE + i * 4, BASE + (i + j) * 4))
    for a, b in hits:
        print('%08x  (pair at %08x)' % (a, b))
        for k in range(-1, 4):
            o = a - BASE + k * 4
            if 0 <= o < len(data):
                for ins in md.disasm(data[o:o + 4], a + k * 4):
                    print('   %08x: %-8s %s' % (ins.address, ins.mnemonic, ins.op_str))
                if (words[(a - BASE) // 4 + k] & 0xffff0000) == 0x3c000000:
                    break
        print()
    print('%d hits' % len(hits))


if __name__ == '__main__':
    main()
