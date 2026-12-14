#!/usr/bin/env python3
"""Load the freestanding MIPS ELF and run E1M1 with simulated board services."""

import argparse
from pathlib import Path
import struct

from unicorn import (Uc, UcError, UC_ARCH_MIPS, UC_HOOK_CODE, UC_HOOK_MEM_INVALID,
    UC_MODE_LITTLE_ENDIAN, UC_MODE_MIPS32)
from unicorn.mips_const import (
    UC_MIPS_REG_A0, UC_MIPS_REG_A1, UC_MIPS_REG_A2,
    UC_MIPS_REG_PC, UC_MIPS_REG_RA, UC_MIPS_REG_SP, UC_MIPS_REG_V0,
)

CALLBACKS = 0x04000000
CONTROL = 0x04100000
SURFACE = 0x04200000
STACK = 0x04400000
HEAP = 0x05000000
HEAP_SIZE = 24 * 1024 * 1024
WAD = 0x08000000
WIDTH, HEIGHT = 720, 576


def page_size(length):
    return (length + 4095) & -4096


def load_elf(cpu, image):
    if image[:6] != b"\x7fELF\x01\x01":
        raise SystemExit("expected a little-endian ELF32 image")
    entry, headers = struct.unpack_from("<II", image, 24)
    stride, count = struct.unpack_from("<HH", image, 42)
    for index in range(count):
        kind, offset, address, _, size, memory, _, _ = struct.unpack_from(
            "<8I", image, headers + index * stride
        )
        if kind != 1 or not memory:
            continue
        start = address & -4096
        cpu.mem_map(start, page_size(address - start + memory))
        cpu.mem_write(address, image[offset:offset + size])
    return entry


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("elf", type=Path)
    parser.add_argument("wad", type=Path)
    args = parser.parse_args()

    cpu = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 | UC_MODE_LITTLE_ENDIAN)
    entry = load_elf(cpu, args.elf.read_bytes())
    wad = args.wad.read_bytes()
    screen_size = WIDTH * HEIGHT * 4
    for addr, length in ((CALLBACKS, 4096), (CONTROL, 4096),
                         (SURFACE, screen_size), (STACK, 0x10000),
                         (HEAP, HEAP_SIZE), (WAD, len(wad))):
        cpu.mem_map(addr, page_size(length))
    cpu.mem_write(WAD, wad)

    def words(address, values):
        cpu.mem_write(address, struct.pack(f"<{len(values)}I", *values))

    args = ("doomgeneric", "-iwad", "DOOM.WAD", "-warp", "1", "1",
            "-nosound", "-nomusic", "-mb", "12")
    argv = CONTROL + 0x100
    cursor = CONTROL + 0x200
    pointers = []
    for arg in args:
        data = arg.encode() + b"\0"
        pointers.append(cursor)
        cpu.mem_write(cursor, data)
        cursor += len(data)
    words(argv, pointers + [0])

    # These stubs return to the engine after the corresponding board callback.
    for i in range(7):
        cpu.mem_write(CALLBACKS + i * 8, struct.pack("<II", 0x03e00008, 0))
    platform = CONTROL + 0x20
    words(platform, [CALLBACKS + i * 8 for i in range(5)])
    words(CONTROL, [platform, pointers[2], WAD, len(wad), HEAP, HEAP_SIZE,
                    CALLBACKS + 5 * 8, CALLBACKS + 6 * 8])

    frames = tick = 0
    stopped = None
    logs = bytearray()

    def service(uc, address, size, _):
        nonlocal frames, tick, stopped
        job = (address - CALLBACKS) // 8
        first = uc.reg_read(UC_MIPS_REG_A0)
        second = uc.reg_read(UC_MIPS_REG_A1)
        if job == 0:
            uc.reg_write(UC_MIPS_REG_V0, SURFACE)
        elif job == 1:
            frames += 1
            if frames == 12:
                uc.emu_stop()
        elif job == 2:
            tick += 1
            uc.reg_write(UC_MIPS_REG_V0, tick)
        elif job == 3:
            tick += first
        elif job == 4:
            uc.reg_write(UC_MIPS_REG_V0, 0)
        elif job == 5:
            logs.extend(uc.mem_read(first, second))
        elif job == 6:
            stopped = first
            uc.emu_stop()

    for i in range(7):
        address = CALLBACKS + i * 8
        cpu.hook_add(UC_HOOK_CODE, service, begin=address, end=address)

    def invalid_access(uc, access, address, size, value, _):
        print(f"invalid MIPS memory access at 0x{address:08x}, "
              f"PC=0x{uc.reg_read(UC_MIPS_REG_PC):08x}")
        return False

    cpu.hook_add(UC_HOOK_MEM_INVALID, invalid_access)
    cpu.reg_write(UC_MIPS_REG_A0, CONTROL)
    cpu.reg_write(UC_MIPS_REG_A1, len(args))
    cpu.reg_write(UC_MIPS_REG_A2, argv)
    cpu.reg_write(UC_MIPS_REG_SP, STACK + 0xffe0)
    cpu.reg_write(UC_MIPS_REG_RA, CALLBACKS + 0x100)
    try:
        cpu.emu_start(entry, CALLBACKS + 0x100, count=200_000_000)
    except UcError as exc:
        raise SystemExit(f"freestanding emulation failed at "
                         f"0x{cpu.reg_read(UC_MIPS_REG_PC):08x}: {exc}") from exc
    finally:
        print(logs.decode(errors="replace"), end="")
    checksum = 2166136261
    colored = 0
    for (pixel,) in struct.iter_unpack("<I", cpu.mem_read(SURFACE, screen_size)):
        checksum = ((checksum ^ pixel) * 16777619) & 0xffffffff
        colored += bool(pixel & 0xffffff)
    print(f"S926 freestanding smoke: frames={frames} colored_pixels={colored} "
          f"framebuffer={checksum:08x} exit={stopped}")
    assert frames == 12 and colored > 10000 and stopped is None


if __name__ == "__main__":
    main()
