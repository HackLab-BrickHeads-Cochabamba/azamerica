"""Build a raw S926 v2.35 application image with the Doom and Wikipedia menu entries."""
import argparse
import struct
import subprocess
from pathlib import Path

BASE = 0x802B0000
LOADER = 0x80A67730
HOOKS = 0x80A68800
END = 0x80A693A4


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stock", type=Path)
    parser.add_argument("loader", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    app = bytearray(args.stock.read_bytes())
    slot = app[LOADER - BASE:END - BASE]
    if len(slot) != END - LOADER or any(slot):
        parser.error("the stock application does not have an empty Doom slot")
    loader = args.loader.read_bytes()
    if not loader or len(loader) > HOOKS - LOADER:
        parser.error("the menu loader does not fit before the hooks")

    obj = args.output.with_suffix(".hooks.o")
    binary = args.output.with_suffix(".hooks.bin")
    source = Path(__file__).with_name("menu_hooks.s")
    subprocess.run(["llvm-mc", "-triple=mipsel", "-filetype=obj",
                    str(source), "-o", str(obj)], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text",
                    str(obj), str(binary)], check=True)
    hooks = binary.read_bytes()
    if len(hooks) > END - HOOKS:
        parser.error("the hooks exceed the Doom slot")

    def replace(address, expected, replacement):
        offset = address - BASE
        if struct.unpack_from("<I", app, offset)[0] != expected:
            parser.error(f"unexpected stock instruction at {address:#010x}")
        struct.pack_into("<I", app, offset, replacement)

    def jump(address, link=False):
        return (0x0C000000 if link else 0x08000000) | ((address >> 2) & 0x03FFFFFF)

    replace(0x80540C08, 0x24040005, 0x24040007)
    replace(0x80540CD8, 0x24040004, 0x24040006)
    replace(0x80540AF0, 0x27BDFFE8, jump(HOOKS))
    replace(0x80540AF4, 0x2C820005, 0)
    replace(0x805468B0, 0x0C1519A6, jump(HOOKS + 0x60, link=True))

    replace(0x8055F628, 0x0C18B372, jump(HOOKS + 0x100, link=True))
    replace(0x80402E28, 0xAEAB9DAC, jump(HOOKS + 0x180))
    replace(0x80402E2C, 0xAD409DB0, 0)
    replace(0x80402E88, 0x8E539DAC, jump(HOOKS + 0x1C0))
    replace(0x80402E8C, 0x24050001, 0)

    replace(0x80402E50, 0x0C0FC9BC, jump(HOOKS + 0x240, link=True))
    replace(0x8052BB70, 0x27BDFFD0, jump(HOOKS + 0x2A0))
    replace(0x8052BB74, 0xAFB00020, 0)

    app[LOADER - BASE:LOADER - BASE + len(loader)] = loader
    app[HOOKS - BASE:HOOKS - BASE + len(hooks)] = hooks
    args.output.write_bytes(app)


if __name__ == "__main__":
    main()
