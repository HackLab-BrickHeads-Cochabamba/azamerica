#!/usr/bin/env python3
"""Rebase a linked MIPS32 little-endian DoomGeneric ELF using emitted RELs."""

import argparse
from pathlib import Path
import struct

from elftools.elf.elffile import ELFFile

R_MIPS_32, R_MIPS_26, R_MIPS_HI16, R_MIPS_LO16 = 2, 4, 5, 6
SUPPORTED = {R_MIPS_32, R_MIPS_26, R_MIPS_HI16, R_MIPS_LO16, 7}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--base", required=True, type=lambda x: int(x, 0))
    args = parser.parse_args()
    image = bytearray(args.input.read_bytes())
    with args.input.open("rb") as stream:
        elf = ELFFile(stream)
        if (elf.elfclass != 32 or not elf.little_endian or
                elf.get_machine_arch() != "MIPS"):
            raise SystemExit("expected little-endian MIPS32 ELF")
        loads = [s for s in elf.iter_segments() if s["p_type"] == "PT_LOAD"]
        if not loads:
            raise SystemExit("ELF has no load segments")
        old_base = min(s["p_vaddr"] for s in loads)
        end = max(s["p_vaddr"] + s["p_memsz"] for s in loads)
        delta = args.base - old_base
        if delta & 0xffff:
            raise SystemExit("base delta must be 64 KiB aligned (MIPS HI16/LO16 pairing)")
        sections = list(elf.iter_sections())
        edits = {"R_MIPS_32": 0, "R_MIPS_26": 0,
                 "R_MIPS_HI16/LO16": 0, "R_MIPS_GPREL16": 0}

        def read_word(offset):
            return struct.unpack_from("<I", image, offset)[0]

        def write_word(offset, value):
            struct.pack_into("<I", image, offset, value & 0xffffffff)

        for relsec in sections:
            if relsec["sh_type"] != "SHT_REL":
                continue
            target = sections[relsec["sh_info"]]
            symtab = sections[relsec["sh_link"]]
            for rel in relsec.iter_relocations():
                kind = rel["r_info_type"]
                if kind not in SUPPORTED:
                    raise SystemExit(f"unsupported MIPS relocation {kind}")
                place = rel["r_offset"]
                offset = target["sh_offset"] + place - target["sh_addr"]
                if kind == 7:  # GPREL16: target and _gp rebase together.
                    edits["R_MIPS_GPREL16"] += 1
                    continue
                symbol = symtab.get_symbol(rel["r_info_sym"])
                value = symbol["st_value"]
                if kind == R_MIPS_32:
                    word = read_word(offset)
                    if old_base <= word < end:
                        write_word(offset, word + delta)
                    elif old_base <= value < end:
                        write_word(offset, word + delta)
                    else:
                        raise SystemExit(f"external/absolute R_MIPS_32 at 0x{place:x}")
                    edits["R_MIPS_32"] += 1
                elif kind == R_MIPS_26:
                    word = read_word(offset)
                    target_addr = ((place + 4) & 0xf0000000) | ((word & 0x03ffffff) << 2)
                    moved = target_addr + delta
                    if (moved & 0xf0000000) != ((place + 4 + delta) & 0xf0000000):
                        raise SystemExit(f"R_MIPS_26 crosses 256 MiB region at 0x{place:x}")
                    write_word(offset, (word & 0xfc000000) | ((moved >> 2) & 0x03ffffff))
                    edits["R_MIPS_26"] += 1
                elif kind == R_MIPS_HI16:
                    word = read_word(offset)
                    hi = ((word & 0xffff) + (delta >> 16)) & 0xffff
                    write_word(offset, (word & 0xffff0000) | hi)
                    edits["R_MIPS_HI16/LO16"] += 1
                elif kind == R_MIPS_LO16:
                    # The aligned delta has no low-half carry, so paired LO16
                    # immediates remain byte-identical.
                    edits["R_MIPS_HI16/LO16"] += 1

        # Program headers and entry point are virtual addresses and must move too.
        struct.pack_into("<I", image, 24, struct.unpack_from("<I", image, 24)[0] + delta)
        phoff = struct.unpack_from("<I", image, 28)[0]
        phentsize, phnum = struct.unpack_from("<HH", image, 42)
        for index in range(phnum):
            pos = phoff + index * phentsize
            p_type = struct.unpack_from("<I", image, pos)[0]
            if p_type == 1:
                for field in (8, 12):  # p_vaddr and p_paddr
                    val = struct.unpack_from("<I", image, pos + field)[0]
                    struct.pack_into("<I", image, pos + field, val + delta)

    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(image)
    print(f"rebased {args.input} from 0x{old_base:08x} to 0x{args.base:08x}; "
          f"delta={delta:+#x}; relocations={edits}")


if __name__ == "__main__":
    main()
