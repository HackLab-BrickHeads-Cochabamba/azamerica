#!/usr/bin/env python3
"""Build the v28 first-person callback, which reads the IWAD on the S926."""

import argparse
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from send import V28_MAX_PAYLOAD

HERE = Path(__file__).resolve().parent


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--turn-test", action="store_true",
                      help="advance the camera heading as the TV repaints")
    mode.add_argument("--remote-test", action="store_true",
                      help="turn from the captured LEFT and RIGHT IR codes")
    mode.add_argument("--walk-test", action="store_true",
                      help="turn and move with four mapped IR codes")
    parser.add_argument("--up-code", type=lambda value: int(value, 16))
    parser.add_argument("--down-code", type=lambda value: int(value, 16))
    args = parser.parse_args()
    if args.walk_test:
        if any(code is None or not 0 <= code <= 0xFFFFFF
               for code in (args.up_code, args.down_code)):
            parser.error("--walk-test requires --up-code and --down-code in hexadecimal")
        up, down = args.up_code & 0xFFFF, args.down_code & 0xFFFF
        if len({up, down, 0, 0x8877, 0x08f7}) != 5:
            parser.error("UP and DOWN codes must be distinct from idle, LEFT and RIGHT")
    defines = []
    if args.remote_test or args.walk_test:
        defines.append("WAD_REMOTE_TEST")
    if args.turn_test:
        defines.append("WAD_TURN_TEST")
    if args.walk_test:
        defines.append("WAD_WALK_TEST")
    with TemporaryDirectory() as tmp:
        directory = Path(tmp)
        obj = directory / "renderer.o"
        subprocess.run(
            ["clang", "--target=mipsel-none-elf", "-march=mips32", "-fPIC",
             "-fno-jump-tables", "-ffreestanding", "-Oz", "-Wall", "-Wextra",
             "-Werror", "-DWAD_FIRST_PERSON", "-DWAD_NETWORK",
             *(f"-D{define}" for define in defines), "-c",
             str(HERE.parent / "v24/wireframe.c"), "-o", obj],
            check=True,
        )
        relocations = subprocess.check_output(["llvm-objdump", "-r", obj], text=True)
        if "RELOCATION RECORDS FOR [.text]" in relocations:
            raise SystemExit("renderer text contains relocations")
        subprocess.run(
            ["llvm-objcopy", "-O", "binary", "--only-section=.text", obj,
             directory / "renderer.bin"],
            check=True,
        )
        source = (HERE / "usb_renderer.s").read_text() + (
            '\n.balign 4\nrenderer:\n.incbin "renderer.bin"\n'
        )
        source = "".join(f".equ {define}, 1\n" for define in defines) + source
        if args.walk_test:
            source = f".equ WALK_UP, {up ^ 0x8877}\n.equ WALK_DOWN, {down ^ 0x8877}\n" + source
        (directory / "payload.s").write_text(source)
        subprocess.run(
            ["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj",
             "payload.s", "-o", "payload.o"],
            cwd=directory, check=True,
        )
        subprocess.run(
            ["llvm-objcopy", "-O", "binary", "--only-section=.text",
             "payload.o", "payload.bin"],
            cwd=directory, check=True,
        )
        payload = (directory / "payload.bin").read_bytes()

    if len(payload) > V28_MAX_PAYLOAD:
        raise SystemExit(f"renderer is {len(payload)} bytes, above v28's {V28_MAX_PAYLOAD}-byte limit")
    output = HERE / ("usb_walk_test.bin" if args.walk_test else
                     "usb_remote_test.bin" if args.remote_test else
                     "usb_turn_test.bin" if args.turn_test else "usb_renderer.bin")
    output.write_bytes(payload)
    print(f"wrote {output} ({len(payload)} bytes)")


if __name__ == "__main__":
    main()
