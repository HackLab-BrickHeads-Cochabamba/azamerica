#!/usr/bin/env python3
"""Run the USB ELF loader through relocation, with optional execution of the headless FB Alpha payload."""

import argparse
from pathlib import Path
import struct

from unicorn import Uc, UC_ARCH_MIPS, UC_HOOK_CODE, UC_MODE_LITTLE_ENDIAN, UC_MODE_MIPS32
from unicorn.mips_const import (UC_MIPS_REG_A0, UC_MIPS_REG_A1, UC_MIPS_REG_A2,
                                UC_MIPS_REG_A3, UC_MIPS_REG_PC, UC_MIPS_REG_RA,
                                UC_MIPS_REG_SP, UC_MIPS_REG_V0, UC_MIPS_REG_V1,
                                UC_MIPS_REG_GP)

PAYLOAD = 0x80A85E60
PAYLOAD_ALIAS = PAYLOAD & 0x1fffffff
CALLBACKS = 0x80B00000
CALLBACKS_ALIAS = CALLBACKS & 0x1fffffff
STACK = 0x0F000000
FILE_BUFFER = 0x86DE6E50
CONTROL = 0x11000000
STOP_HIGH = CALLBACKS + 0x100
STOP_LOW = CALLBACKS_ALIAS + 0x100
WAD = 0x86342510
CODE_ALLOC = 0x86E870A0
DOOM_HEAP = 0x86F50000
APIS = {
    0x8066B438: "fsize", 0x8066ADF0: "fopen", 0x8066B2A8: "fread",
    0x8066AF18: "fclose", 0x8051F0A8: "malloc", 0x8051F0E8: "free",
    0x8046BA38: "thread_create",
}


def align(value):
    return (value + 0xfff) & ~0xfff


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("payload", type=Path)
    parser.add_argument("elf", type=Path)
    parser.add_argument("expected_rebased_elf", type=Path)
    parser.add_argument("--stop-at-entry", action="store_true")
    parser.add_argument("--game", type=Path)
    parser.add_argument("--sprites", type=Path)
    args = parser.parse_args()
    if bool(args.game) != bool(args.sprites):
        parser.error("--game and --sprites must be supplied together")
    fba = args.game is not None
    paths = {b"MSLUGX.ELF" if fba else b"DOOM.ELF": args.elf.read_bytes()}
    if fba:
        paths[b"mslugx.zip"] = args.game.read_bytes()
        paths[b"MSLUGX.CROM"] = args.sprites.read_bytes()
    file_buffer = 0x86000000 if fba else FILE_BUFFER
    runtime_heap = 0x87500000 if fba else DOOM_HEAP
    apis = dict(APIS)
    if fba:
        apis[0x80771330] = "seek"
    payload, elf_bytes = args.payload.read_bytes(), args.elf.read_bytes()
    expected_bytes = args.expected_rebased_elf.read_bytes()
    if len(payload) > 4448:
        raise SystemExit("loader exceeds the v28 callback slot")
    entry, phoff = struct.unpack_from("<II", elf_bytes, 24)
    phentsize, phnum = struct.unpack_from("<HH", elf_bytes, 42)
    load_segments = []
    for i in range(phnum):
        p = struct.unpack_from("<8I", elf_bytes, phoff + i * phentsize)
        if p[0] == 1 and p[5]:
            load_segments.append({"vaddr": p[2], "offset": p[1],
                                  "filesz": p[4], "memsz": p[5]})
    if not load_segments:
        raise SystemExit("ELF has no PT_LOAD segments")

    cpu = Uc(UC_ARCH_MIPS, UC_MODE_LITTLE_ENDIAN | UC_MODE_MIPS32)
    pages = set()

    def map_range(address, size):
        start = address & ~0xfff
        end = align(address + size)
        uncovered = [page for page in range(start, end, 0x1000) if page not in pages]
        span = None
        for page in uncovered:
            if span is None:
                span = page
            elif page != previous + 0x1000:
                cpu.mem_map(span, previous + 0x1000 - span)
                span = page
            previous = page
        if span is not None:
            cpu.mem_map(span, previous + 0x1000 - span)
        pages.update(uncovered)

    def map_alias(address, size):
        map_range(address, size)
        if 0x80000000 <= address < 0xc0000000:
            map_range(address & 0x1fffffff, size)

    for address, size in ((PAYLOAD, 4448), (STACK, 0x10000),
                          (file_buffer, max(len(elf_bytes), 0x200000)), (CONTROL, 0x1000),
                          (CALLBACKS, 0x1000)):
        map_alias(address, size)
    cpu.mem_write(PAYLOAD, payload)
    cpu.mem_write(PAYLOAD_ALIAS, payload)
    cpu.mem_write(STOP_HIGH, b"\0\0\0\0")
    cpu.mem_write(STOP_LOW, b"\0\0\0\0")

    old_base = min(s["vaddr"] for s in load_segments)
    new_base = (CODE_ALLOC + 0xffff) & 0xffff0000
    for seg in load_segments:
        map_alias(new_base + seg["vaddr"] - old_base, seg["memsz"])
    # Allocate enough modeled AppPool space for code and Doom's runtime heap.
    map_alias(CODE_ALLOC, 0x10000)
    map_alias(runtime_heap, 0x1800000 if fba else 0x1000)

    api_addresses = set(apis) | {address & 0x1fffffff for address in apis}
    for address in api_addresses:
        map_range(address, 0x1000)
        cpu.mem_write(address, struct.pack("<II", 0x03e00008, 0))

    expected_entry = struct.unpack_from("<I", expected_bytes, 24)[0]
    state = {"file_pos": 0, "malloc_index": 0, "task_entry": 0,
             "read": bytearray(), "probe": CONTROL + 0x40,
             "doom_entry": expected_entry, "stop_at_entry": False}
    allocations = [file_buffer, CODE_ALLOC, runtime_heap]
    descriptors = {}
    firmware_gp = 0x80900000

    def physical(address):
        return address & 0x1fffffff if 0x80000000 <= address < 0xc0000000 else address

    def read_name(uc, pointer):
        name = bytearray()
        for offset in range(64):
            char = uc.mem_read(physical(pointer + offset), 1)
            if char == b"\0":
                return bytes(name)
            name.extend(char)
        raise AssertionError("unterminated firmware filename")

    def api_call(uc, address, size, _):
        name = apis[address | 0x80000000]
        a0 = uc.reg_read(UC_MIPS_REG_A0)
        a1 = uc.reg_read(UC_MIPS_REG_A1)
        a2 = uc.reg_read(UC_MIPS_REG_A2)
        a3 = uc.reg_read(UC_MIPS_REG_A3)
        if fba:
            assert uc.reg_read(UC_MIPS_REG_GP) == firmware_gp
        if name == "fsize":
            result = len(paths[read_name(uc, a0)])
        elif name == "fopen":
            assert read_name(uc, a1) == b"r"
            filename = read_name(uc, a0)
            result = 0xffffffff
            if filename in paths:
                result = 3
                while result in descriptors:
                    result += 1
                descriptors[result] = [filename, 0]
        elif name == "fread":
            assert a1 == 1
            desc = descriptors[a3]
            position = desc[1]
            data = paths[desc[0]][position:position + a2]
            uc.mem_write(physical(a0), data)
            desc[1] += len(data)
            if desc[0].endswith(b".ELF"):
                state["read"].extend(data)
            result = len(data)
        elif name == "fclose":
            del descriptors[a0]
            result = 0
        elif name == "seek":
            assert a3 == 0
            sp = uc.reg_read(UC_MIPS_REG_SP)
            whence = struct.unpack("<I", uc.mem_read(physical(sp + 16), 4))[0]
            desc = descriptors[a0]
            assert whence in (0, 2)
            position = a2 + (len(paths[desc[0]]) if whence == 2 else 0)
            assert position <= len(paths[desc[0]])
            desc[1] = position
            uc.reg_write(UC_MIPS_REG_V1, 0)
            result = position
        elif name == "malloc":
            result = allocations[state["malloc_index"]]
            state["malloc_index"] += 1
        elif name == "free":
            result = 0
        else:
            state["task_entry"] = a0
            result = 0x4444
        uc.reg_write(UC_MIPS_REG_V0, result)

    for address in api_addresses:
        cpu.hook_add(UC_HOOK_CODE, api_call, begin=address, end=address)

    def stop(uc, address, size, _):
        uc.emu_stop()

    cpu.hook_add(UC_HOOK_CODE, stop, begin=STOP_HIGH, end=STOP_HIGH)
    cpu.hook_add(UC_HOOK_CODE, stop, begin=STOP_LOW, end=STOP_LOW)

    def enter_doom(uc, address, size, _):
        state["stop_at_entry"] = True
        if not fba or args.stop_at_entry:
            uc.emu_stop()

    cpu.hook_add(UC_HOOK_CODE, enter_doom, begin=expected_entry, end=expected_entry)
    cpu.hook_add(UC_HOOK_CODE, enter_doom,
                 begin=expected_entry & 0x1fffffff,
                 end=expected_entry & 0x1fffffff)

    cpu.reg_write(UC_MIPS_REG_SP, STACK + 0xffe0)
    cpu.reg_write(UC_MIPS_REG_GP, firmware_gp)
    cpu.reg_write(UC_MIPS_REG_RA, STOP_LOW)
    cpu.reg_write(UC_MIPS_REG_A0, 1)
    cpu.reg_write(UC_MIPS_REG_A1, WAD)
    cpu.reg_write(UC_MIPS_REG_A2, 11159840)
    cpu.reg_write(UC_MIPS_REG_A3, state["probe"])
    cpu.emu_start(PAYLOAD_ALIAS, STOP_LOW, timeout=120_000_000 if fba else 0,
                  count=(40_000_000 if args.stop_at_entry else 1_500_000_000) if fba else 2_000_000)
    if fba:
        probe = struct.unpack("<I", cpu.mem_read(state["probe"], 4))[0]
        assert state["stop_at_entry"], f"did not enter relocated ELF: {probe:08x}"
        assert bytes(state["read"]) == elf_bytes
        if args.stop_at_entry:
            assert probe >> 16 == 0xAA0A
            print(f"S926 FB Alpha loader reached relocated entry; probe={probe:08x}")
            return
        assert probe >> 16 == 0xAC07, f"FBA failed: probe={probe:08x}, PC={cpu.reg_read(UC_MIPS_REG_PC):08x}"
        assert not descriptors
        print(f"Rebased S926 FB Alpha ran 120 frames; probe={probe:08x}")
        return
    assert state["task_entry"], "callback did not start its loader task"

    cpu.reg_write(UC_MIPS_REG_SP, STACK + 0xffe0)
    cpu.reg_write(UC_MIPS_REG_RA, STOP_HIGH)
    cpu.reg_write(UC_MIPS_REG_A0, 0)
    try:
        cpu.emu_start(state["task_entry"], STOP_HIGH, count=15_000_000)
    except Exception as exc:
        raise SystemExit(f"USB loader fault at 0x{cpu.reg_read(UC_MIPS_REG_PC):08x}: {exc}") from exc

    probe = struct.unpack("<I", cpu.mem_read(state["probe"], 4))[0]
    if not state["stop_at_entry"]:
        raise SystemExit(f"loader did not reach Doom entry; PC=0x{cpu.reg_read(UC_MIPS_REG_PC):08x} "
                         f"probe=0x{probe:08x}")
    assert probe >> 16 == 0xAA0A, f"unexpected loaded probe 0x{probe:08x}"
    assert bytes(state["read"]) == elf_bytes, "USB read was incomplete"

    expected = []
    _, expected_phoff = struct.unpack_from("<II", expected_bytes, 24)
    expected_phentsize, expected_phnum = struct.unpack_from("<HH", expected_bytes, 42)
    expected_segments = []
    for i in range(expected_phnum):
        p = struct.unpack_from("<8I", expected_bytes,
                               expected_phoff + i * expected_phentsize)
        if p[0] == 1 and p[5]:
            expected_segments.append({"vaddr": p[2], "offset": p[1], "filesz": p[4]})
    for seg, exp in zip(load_segments, expected_segments):
        address = new_base + (seg["vaddr"] - old_base)
        actual = bytes(cpu.mem_read(address & 0x1fffffff, seg["filesz"]))
        assert exp["vaddr"] == address
        original = expected_bytes[exp["offset"]:exp["offset"] + exp["filesz"]]
        expected.append(actual == original)
    assert all(expected), f"relocated PT_LOAD bytes differ: {expected}"
    print(f"USB Doom loader smoke: ELF read={len(elf_bytes)} bytes "
          f"entry=0x{entry:08x} reached=yes relocated_segments={len(expected)} "
          f"probe=0x{probe:08x}")


if __name__ == "__main__":
    main()
