#!/usr/bin/env python3
"""Build a v27 display-test payload from the desktop first-person renderer."""

import argparse
import ctypes
from itertools import groupby
from pathlib import Path
import struct
import subprocess
from tempfile import TemporaryDirectory

from send import MAX_PAYLOAD

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
WIDTH, HEIGHT = 720, 260


def render(wad, directory):
    library = directory / "frame.so"
    subprocess.run(
        ["cc", "-O2", "-shared", "-fPIC", "-DWAD_FIRST_PERSON",
         str(HERE.parent / "v24/wireframe.c"), "-o", str(library)],
        check=True,
    )
    draw = ctypes.CDLL(str(library)).paint_first_person
    draw.argtypes = [ctypes.POINTER(ctypes.c_uint32), ctypes.c_char_p, ctypes.c_uint]
    draw.restype = None
    surface = (ctypes.c_uint32 * (WIDTH * HEIGHT))()
    draw(surface, wad, len(wad))
    if not surface[0]:
        raise SystemExit("the WAD did not produce a first-person view")
    return surface


def encode(surface):
    palette = {}
    columns = []
    for x in range(0, WIDTH, 3):
        column = (surface[y * WIDTH + x] for y in range(0, HEIGHT, 2))
        runs = bytearray()
        for color, pixels in groupby(column):
            index = palette.setdefault(color, len(palette))
            if index >= 256:
                raise SystemExit("the v27 frame preview supports up to 256 colors")
            runs.extend((sum(1 for _ in pixels), index))
        columns.append(bytes(runs))
    groups = bytearray()
    for column, duplicates in groupby(columns):
        groups.append(sum(1 for _ in duplicates))
        groups.extend(column)
    return struct.pack(f"<{len(palette)}I", *palette), groups


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("wad", nargs="?", type=Path, default=ROOT / "DOOM.WAD")
    parser.add_argument("-o", "--output", type=Path, default=HERE / "frame_preview.bin")
    parser.add_argument("--preview", type=Path, help="also write a PPM reference frame")
    args = parser.parse_args()

    with TemporaryDirectory() as tmp:
        directory = Path(tmp)
        surface = render(args.wad.read_bytes(), directory)
        palette, runs = encode(surface)
        (directory / "palette.bin").write_bytes(palette)
        (directory / "runs.bin").write_bytes(runs)
        source = (HERE / "frame_preview.s").read_text() + (
            '\n.balign 4\npalette:\n.incbin "palette.bin"\n'
            'runs:\n.incbin "runs.bin"\n.balign 4\n'
        )
        (directory / "frame.s").write_text(source)
        subprocess.run(
            ["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj",
             "frame.s", "-o", "frame.o"],
            cwd=directory, check=True,
        )
        subprocess.run(
            ["llvm-objcopy", "-O", "binary", "--only-section=.text", "frame.o", "frame.bin"],
            cwd=directory, check=True,
        )
        payload = (directory / "frame.bin").read_bytes()
        if len(payload) > MAX_PAYLOAD:
            raise SystemExit(f"frame preview is {len(payload)} bytes, above v27's {MAX_PAYLOAD}-byte limit")
        args.output.write_bytes(payload)
        if args.preview:
            rgb = bytes(channel for color in surface for channel in
                        ((color >> 16) & 255, (color >> 8) & 255, color & 255))
            args.preview.write_bytes(f"P6\n{WIDTH} {HEIGHT}\n255\n".encode() + rgb)

    print(f"wrote {args.output} ({len(payload)} bytes)")


if __name__ == "__main__":
    main()
