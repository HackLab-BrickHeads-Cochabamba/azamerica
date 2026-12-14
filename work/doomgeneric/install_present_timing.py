"""Install timing wrappers around calls in the S926 display commit."""
import argparse
from pathlib import Path
import struct
import subprocess

BASE = 0x802B0000
START = 0x80A69310
END = 0x80A693A4


def jal(address):
    return 0x0C000000 | ((address >> 2) & 0x03FFFFFF)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("app", "output"):
        parser.add_argument(name, type=Path)
    args = parser.parse_args()
    app = bytearray(args.app.read_bytes())
    obj = args.output.with_suffix(".timing.o")
    binary = args.output.with_suffix(".timing.bin")
    source = Path(__file__).with_name("present_timing.s")
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32",
                    "-filetype=obj", str(source), "-o", str(obj)], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text",
                    str(obj), str(binary)], check=True)
    symbols = {}
    for line in subprocess.check_output(["llvm-nm", str(obj)], text=True).splitlines():
        offset, _, name = line.split()
        symbols[name] = int(offset, 16)
    patch = binary.read_bytes()
    slot = app[START - BASE:END - BASE]
    if len(slot) != END - START or any(slot) or len(patch) > len(slot):
        parser.error("the timing wrappers do not fit in the reserved slot")
    for call, original, name in (
        (0x80470060, 0x8046F6C8, "time_prepare"),
        (0x80470088, 0x80407308, "time_submit"),
    ):
        offset = call - BASE
        if struct.unpack_from("<I", app, offset)[0] != jal(original):
            parser.error(f"unexpected call at {call:#010x}")
        struct.pack_into("<I", app, offset, jal(START + symbols[name]))
    app[START - BASE:START - BASE + len(patch)] = patch
    args.output.write_bytes(app)


if __name__ == "__main__":
    main()
