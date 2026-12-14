"""Add the validated USB HID hooks to a Doom menu application image."""
import argparse
from pathlib import Path
import struct
import subprocess

BASE = 0x802B0000
START = 0x80A68AE0
END = 0x80A693A4


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("app", type=Path)
    parser.add_argument("elf", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    app = bytearray(args.app.read_bytes())
    slot = app[START - BASE:END - BASE]
    if len(slot) != END - START or any(slot):
        parser.error("the keyboard slot overlaps existing firmware")
    symbols = {}
    for line in subprocess.check_output(["llvm-nm", str(args.elf)], text=True).splitlines():
        fields = line.split()
        if len(fields) == 3:
            symbols[fields[2]] = int(fields[0], 16)
    payload = args.output.with_suffix(".keyboard.bin")
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text",
                    str(args.elf), str(payload)], check=True)
    program = payload.read_bytes()
    if len(program) > len(slot) or not START <= symbols["keyboard_end"] <= END:
        parser.error("keyboard code or state exceeds the slot")

    for address, expected, name in (
        (0x809FFAC0, 0x80452CA8, "keyboard_attach"),
        (0x809FFAC4, 0x8045316C, "keyboard_detach"),
    ):
        target = symbols[name]
        offset = address - BASE
        if not START <= target < START + len(program):
            parser.error(f"{name} is outside the keyboard code")
        if struct.unpack_from("<I", app, offset)[0] != expected:
            parser.error(f"unexpected stock driver entry at {address:#x}")
        struct.pack_into("<I", app, offset, target)
    app[START - BASE:START - BASE + len(program)] = program
    args.output.write_bytes(app)
    print(f"keyboard capture address: {symbols['s926_keyboard_capture']:#010x}")


if __name__ == "__main__":
    main()
