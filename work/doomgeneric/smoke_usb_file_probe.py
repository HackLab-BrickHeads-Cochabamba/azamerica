#!/usr/bin/env python3
"""Exercise the USB ELF probe callback with mocked S926 file/task services."""

import argparse
from pathlib import Path
import struct

from unicorn import Uc, UC_ARCH_MIPS, UC_HOOK_CODE, UC_MODE_LITTLE_ENDIAN, UC_MODE_MIPS32
from unicorn.mips_const import (UC_MIPS_REG_A0, UC_MIPS_REG_A1, UC_MIPS_REG_A2,
                                UC_MIPS_REG_A3, UC_MIPS_REG_PC, UC_MIPS_REG_RA,
                                UC_MIPS_REG_SP, UC_MIPS_REG_V0)

PAYLOAD = 0x80A85E60
PAYLOAD_ALIAS = PAYLOAD & 0x1fffffff
CALLBACKS = 0x80B00000
CALLBACKS_ALIAS = CALLBACKS & 0x1fffffff
STACK = 0x0F000000
HEAP = 0x10000000
CONTROL = 0x11000000
STOP_HIGH = CALLBACKS + 0x100
STOP_LOW = CALLBACKS_ALIAS + 0x100
APIS = {
    0x8066B438: "fsize",
    0x8066ADF0: "fopen",
    0x8066B2A8: "fread",
    0x8066AF18: "fclose",
    0x8051F0A8: "malloc",
    0x8051F0E8: "free",
    0x8046BA38: "thread_create",
}


def align(value):
    return (value + 0xfff) & ~0xfff


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("payload", type=Path)
    parser.add_argument("elf", type=Path)
    args = parser.parse_args()
    payload = args.payload.read_bytes()
    elf = args.elf.read_bytes()
    if len(payload) > 4448:
        raise SystemExit("callback exceeds v28 payload slot")

    cpu = Uc(UC_ARCH_MIPS, UC_MODE_LITTLE_ENDIAN | UC_MODE_MIPS32)
    pages = set()

    def map_range(address, size):
        start = address & ~0xfff
        end = align(address + size)
        for page in range(start, end, 0x1000):
            if page not in pages:
                cpu.mem_map(page, 0x1000)
                pages.add(page)

    for address, size in ((PAYLOAD, 4448), (PAYLOAD_ALIAS, 4448),
                          (STACK, 0x10000), (HEAP, 0x200000),
                          (CONTROL, 0x1000), (CALLBACKS, 0x1000),
                          (CALLBACKS_ALIAS, 0x1000)):
        map_range(address, size)
    cpu.mem_write(PAYLOAD, payload)
    cpu.mem_write(PAYLOAD_ALIAS, payload)
    cpu.mem_write(STOP_HIGH, b"\x00\x00\x00\x00")
    cpu.mem_write(STOP_LOW, b"\x00\x00\x00\x00")

    api_addresses = set(APIS) | {address & 0x1fffffff for address in APIS}
    for address in api_addresses:
        map_range(address, 0x1000)
    # Each API stub returns to the caller; the hook supplies v0 and side effects.
    for address in api_addresses:
        cpu.mem_write(address, struct.pack("<II", 0x03e00008, 0))

    state = {"file_pos": 0, "malloc_next": HEAP, "freed": 0,
             "task_entry": 0, "read": bytearray(), "probe": CONTROL + 0x40}

    def api_call(uc, address, size, _):
        name = APIS.get(address, APIS[address | 0x80000000])
        a0 = uc.reg_read(UC_MIPS_REG_A0)
        a1 = uc.reg_read(UC_MIPS_REG_A1)
        a2 = uc.reg_read(UC_MIPS_REG_A2)
        a3 = uc.reg_read(UC_MIPS_REG_A3)
        if name == "fsize":
            assert uc.mem_read(a0, 9) == b"DOOM.ELF\0"
            result = len(elf)
        elif name == "fopen":
            assert uc.mem_read(a0, 9) == b"DOOM.ELF\0"
            assert uc.mem_read(a1, 2) == b"r\0"
            result = 0x3333
        elif name == "fread":
            assert a1 == 1 and a3 == 0x3333
            amount = min(a2, len(elf) - state["file_pos"])
            data = elf[state["file_pos"]:state["file_pos"] + amount]
            uc.mem_write(a0, data)
            state["read"].extend(data)
            state["file_pos"] += amount
            result = amount
        elif name == "fclose":
            assert a0 == 0x3333
            result = 0
        elif name == "malloc":
            result = state["malloc_next"]
            state["malloc_next"] = align(result + a0)
        elif name == "free":
            assert a0 == HEAP
            state["freed"] += 1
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
    cpu.reg_write(UC_MIPS_REG_SP, STACK + 0xffe0)
    cpu.reg_write(UC_MIPS_REG_RA, STOP_LOW)
    cpu.reg_write(UC_MIPS_REG_A0, 1)
    cpu.reg_write(UC_MIPS_REG_A1, 0)
    cpu.reg_write(UC_MIPS_REG_A2, 0)
    cpu.reg_write(UC_MIPS_REG_A3, state["probe"])
    try:
        cpu.emu_start(PAYLOAD_ALIAS, STOP_LOW, count=2_000_000)
    except Exception as exc:
        raise SystemExit(f"callback emulation fault at 0x{cpu.reg_read(UC_MIPS_REG_PC):08x}: {exc}") from exc
    assert state["task_entry"] != 0, "callback did not create its USB task"

    cpu.reg_write(UC_MIPS_REG_SP, STACK + 0xffe0)
    cpu.reg_write(UC_MIPS_REG_RA, STOP_HIGH)
    cpu.reg_write(UC_MIPS_REG_A0, 0)
    cpu.emu_start(state["task_entry"], STOP_HIGH, count=10_000_000)
    probe = struct.unpack("<I", cpu.mem_read(state["probe"], 4))[0]
    expected = 0xA9070000 | (len(elf) & 0xffff)
    assert probe == expected, f"probe 0x{probe:08x}, expected 0x{expected:08x}"
    assert bytes(state["read"]) == elf, "USB worker did not read the whole ELF"
    assert state["freed"] == 1, "temporary ELF buffer was not freed"
    print(f"USB file probe smoke: bytes={len(elf)} read_exact=yes "
          f"header=ELF32-LE-MIPS probe=0x{probe:08x} freed=1")


if __name__ == "__main__":
    main()
