"""Install the linked keyboard diagnostic into the stock S926 v2.35 app."""
import argparse
import struct
import subprocess
from pathlib import Path

BASE = 0x802B0000
START = 0x80A67740
END = 0x80A693A4


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stock", type=Path)
    parser.add_argument("elf", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    app = bytearray(args.stock.read_bytes())
    slot = app[START - BASE:END - BASE]
    if len(slot) != END - START or any(slot):
        parser.error("expected an empty stock diagnostic slot")

    symbols = {}
    for line in subprocess.check_output(["llvm-nm", str(args.elf)], text=True).splitlines():
        fields = line.split()
        if len(fields) == 3:
            symbols[fields[2]] = int(fields[0], 16)
    binary = args.output.with_suffix(".probe.bin")
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text",
                    str(args.elf), str(binary)], check=True)
    probe = binary.read_bytes()
    if len(probe) > len(slot):
        parser.error("probe exceeds the diagnostic slot")
    for address, expected, name in (
        (0x809FF53C, 0x804532F0, "keyboard_hid_init"),
        (0x809FFABC, 0x80452C2C, "keyboard_match"),
        (0x809FFAC0, 0x80452CA8, "keyboard_attach"),
        (0x809FFAC4, 0x8045316C, "keyboard_detach"),
    ):
        target = symbols.get(name, 0)
        if not START <= target < START + len(probe):
            parser.error(f"{name} is outside the linked probe")
        offset = address - BASE
        if struct.unpack_from("<I", app, offset)[0] != expected:
            parser.error(f"unexpected stock pointer at {address:#x}")
        struct.pack_into("<I", app, offset, target)
    for address, expected, name in (
        (0x8062ACF8, 0x0C1472F4, "keyboard_trace_queue"),
        (0x80445008, 0x0C111FC1, "keyboard_trace_enumerate"),
        (0x80446DC0, 0x0C111FC1, "keyboard_trace_enumerate"),
        *((address, 0x0C16E580, "keyboard_trace_notification")
          for address in (0x8055F520, 0x8055FFD0, 0x80560020,
                          0x805601A8, 0x805601B8)),
        (0x80443340, 0x0C110E10, "keyboard_trace_usb_init"),
        (0x80443878, 0x0240F809, "keyboard_trace_step"),
    ):
        target = symbols.get(name, 0)
        offset = address - BASE
        if not START <= target < START + len(probe):
            parser.error(f"{name} is outside the linked probe")
        if struct.unpack_from("<I", app, offset)[0] != expected:
            parser.error(f"unexpected stock call at {address:#x}")
        struct.pack_into("<I", app, offset,
                         0x0C000000 | ((target >> 2) & 0x03FFFFFF))

    paint = 0x8051F770 - BASE
    if app[paint:paint + 16] != bytes.fromhex("d0ffbd27a0800c3cffff8930ffffab30"):
        parser.error("unexpected stock paint prologue")
    target = symbols["keyboard_paint"]
    if not START <= target < START + len(probe):
        parser.error("paint hook is outside the linked probe")
    struct.pack_into("<II", app, paint, 0x08000000 | ((target >> 2) & 0x03FFFFFF), 0)

    app[START - BASE:START - BASE + len(probe)] = probe
    marker = 0x80914F60 - BASE
    if app[marker:marker + 15] != b"USBSerial_Init\0":
        parser.error("expected the stock UART startup label")
    app[marker:marker + 15] = b"USBProbe17Init\0"
    args.output.write_bytes(app)


if __name__ == "__main__":
    main()
