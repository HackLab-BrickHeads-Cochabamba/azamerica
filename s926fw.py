#!/usr/bin/env python3
"""
s926fw.py - unpack / patch / repack AZ America S926 (Novatek NT78320) update images.

The update .bin is a big-endian container header ("APP1NT78" / "GzRo100a")
followed by one LZMA stream per section, then 64 KiB-aligned flash regions
(resource container, satellite DB, second DB).

The LZMA streams are produced by the vendor tool ZIP2006 (LZMA SDK + an
"address transform").  This script shells out to that tool via Wine, because
its output is bit-exact and reimplementing the transform is not required:

    wine zip2006.exe d <stream.z> <image.bin>     # decompress
    wine zip2006.exe e <image.bin> <stream.z>     # compress

Layout of the update file (all offsets big-endian unless noted).  The
container is one block whose length is ``payload_len``, measured from the
container header at file offset 0x38 (not from the stream at 0x58):

    +0x00  0x31415926            magic
    +0x04  "APP1NT78"            container id / SoC family
    +0x0c  0x00010001            version
    +0x10  0xaa550001            marker
    +0x14  u32  payload_len      header + streams + 4-byte parity word
    +0x18  u32  load_addr        0x802b0000
    +0x1c  u32  entry            0x802b01bc
    +0x20  0x00010000
    +0x24  "GzRo100a"            section name
    +0x2c  0x00000002
    +0x30  "GZ\\0\\0"
    +0x3c  u32  app_stream_len   length of the APP1 LZMA stream
    +0x44  "AudioDSP"
    +0x4c  u32  dsp_crc          unknown digest over the DSP section
    +0x50  u32  dsp_len          AudioDSP container: 0x34 header + stream
    +0x54  u32  dsp_off          offset of the DSP LZMA stream from +0x58
    +0x58        APP1 LZMA stream (app_stream_len bytes)
    +...   0x34  AudioDSP container header (its own "9Z" header)
    +...         AudioDSP LZMA stream (dsp_len - 0x34 bytes)
    +...   4     parity word: XOR of little-endian u32 words over
                 [header, checksum), stored little-endian.  This is the
                 check the NT78320 BootManager calls "Image Parity".
    +...         per-image blob, then 0xff fill up to the next 64 KiB
                 flash region

A whole-block checksum is mandatory: BootManager V1.8 rejects a mismatched
word with "Image Parity Fail".  Rebuilding without recomputing it (the
earlier E030 failure) produces an image the receiver refuses.
"""

from __future__ import annotations

import argparse
import os
import struct
import subprocess
import sys
import tempfile

MAGIC = 0x31415926
FILE_BASE = 0x38   # container header starts here in the update file
HDR = 0x58

F_PAYLOAD_LEN = 0x14
F_LOAD = 0x18
F_ENTRY = 0x1C
F_APP_STREAM_LEN = 0x3C
F_DSP_LEN = 0x50
F_DSP_OFF = 0x54

# flash offset of the region following the app container (64 KiB aligned)
NEXT_REGION_FLASH = 0x3D0000
# update file offset 0x38 maps to flash 0x10000
FILE_TO_FLASH = 0x10000 - 0x38


def xor_words(data: bytes) -> int:
    """XOR of little-endian u32 words, as used by the BootManager parity check."""
    n = len(data) & ~3
    value = 0
    for off in range(0, n, 4):
        value ^= struct.unpack_from("<I", data, off)[0]
    return value


def block_checksum(header: bytes, body: bytes) -> int:
    """Parity word over the container header plus everything before the word."""
    return xor_words(header + body)


class Image:
    def __init__(self, path: str):
        self.path = path
        with open(path, "rb") as fh:
            self.data = bytearray(fh.read())

    # -- accessors ---------------------------------------------------
    def u32(self, off: int) -> int:
        return struct.unpack_from(">I", self.data, FILE_BASE + off)[0]

    @property
    def payload_len(self) -> int:
        return self.u32(F_PAYLOAD_LEN)

    @property
    def app_stream_len(self) -> int:
        return self.u32(F_APP_STREAM_LEN)

    @property
    def dsp_off(self) -> int:
        return self.u32(F_DSP_OFF)

    @property
    def dsp_len(self) -> int:
        return self.u32(F_DSP_LEN)

    @property
    def load_addr(self) -> int:
        return self.u32(F_LOAD)

    @property
    def entry(self) -> int:
        return self.u32(F_ENTRY)

    @property
    def payload_start(self) -> int:
        return FILE_BASE + HDR

    @property
    def payload_end(self) -> int:
        """End of the checksummed container block (just past the parity word)."""
        return FILE_BASE + self.payload_len

    @property
    def app_stream(self) -> bytes:
        s = self.payload_start
        return bytes(self.data[s:s + self.app_stream_len])

    @property
    def dsp_container(self) -> bytes:
        """0x34-byte AudioDSP header plus its stream (dsp_len bytes total)."""
        s = self.payload_start + self.app_stream_len
        return bytes(self.data[s:s + self.dsp_len])

    @property
    def next_region_off(self) -> int:
        return NEXT_REGION_FLASH - FILE_TO_FLASH

    @property
    def stored_parity(self) -> int:
        return struct.unpack_from("<I", self.data, self.payload_end - 4)[0]

    @property
    def computed_parity(self) -> int:
        return xor_words(bytes(self.data[FILE_BASE:self.payload_end - 4]))

    @property
    def tail(self) -> bytes:
        return bytes(self.data[self.next_region_off:])

    def describe(self) -> str:
        parity_ok = self.stored_parity == self.computed_parity
        lines = [
            f"file            {self.path}",
            f"size            {len(self.data)} (0x{len(self.data):x})",
            f"magic           {bytes(self.data[FILE_BASE:FILE_BASE + 8]).decode('latin1')}",
            f"load / entry    0x{self.load_addr:08x} / 0x{self.entry:08x}",
            f"payload_len     0x{self.payload_len:x}  (block ends at file 0x{self.payload_end:x}",
            f"                        = flash 0x{self.payload_end + FILE_TO_FLASH:x})",
            f"app_stream_len  0x{self.app_stream_len:x}",
            f"dsp_off/len     0x{self.dsp_off:x} / 0x{self.dsp_len:x}",
            f"parity          0x{self.stored_parity:08x} stored, "
            f"0x{self.computed_parity:08x} computed  {'OK' if parity_ok else 'MISMATCH'}",
            f"next region     flash 0x{NEXT_REGION_FLASH:06x} = file 0x{self.next_region_off:x}",
            f"tail            {len(self.tail)} bytes",
        ]
        return "\n".join(lines)


# -- vendor LZMA tool plumbing -------------------------------------------

def _tool_cmd(zip2006: str, wine: str) -> list[str]:
    # absolute path: the helper runs with cwd set to a temp directory
    tool = os.path.abspath(zip2006)
    cmd = [tool] if os.access(tool, os.X_OK) and not tool.lower().endswith(".exe") else [wine, tool]
    return cmd


def lz_decompress(stream: bytes, zip2006: str, wine: str) -> bytes:
    with tempfile.TemporaryDirectory() as td:
        src = os.path.join(td, "in.z")
        dst = os.path.join(td, "out.bin")
        with open(src, "wb") as fh:
            fh.write(stream)
        subprocess.run(_tool_cmd(zip2006, wine) + ["d", src, dst],
                       check=True, cwd=td, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        with open(dst, "rb") as fh:
            return fh.read()


def lz_compress(image: bytes, zip2006: str, wine: str) -> bytes:
    with tempfile.TemporaryDirectory() as td:
        src = os.path.join(td, "in.bin")
        dst = os.path.join(td, "out.z")
        with open(src, "wb") as fh:
            fh.write(image)
        subprocess.run(_tool_cmd(zip2006, wine) + ["e", src, dst],
                       check=True, cwd=td, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        with open(dst, "rb") as fh:
            return fh.read()


# -- commands -------------------------------------------------------------

def cmd_info(args) -> None:
    print(Image(args.image).describe())


def cmd_parity(args) -> None:
    """Check, and optionally repair, the container parity word."""
    img = Image(args.image)
    stored, computed = img.stored_parity, img.computed_parity
    print(f"stored   0x{stored:08x}")
    print(f"computed 0x{computed:08x}")
    if stored == computed:
        print("parity OK")
    else:
        print("parity MISMATCH - BootManager would report 'Image Parity Fail'")
    if args.fix:
        struct.pack_into("<I", img.data, img.payload_end - 4, computed)
        open(args.fix, "wb").write(img.data)
        print(f"wrote {args.fix} with parity 0x{computed:08x}")


def cmd_unpack(args) -> None:
    img = Image(args.image)
    os.makedirs(args.outdir, exist_ok=True)
    p = lambda name: os.path.join(args.outdir, name)

    app_z = img.app_stream
    open(p("app.z"), "wb").write(app_z)
    open(p("dsp.z"), "wb").write(img.dsp_container)
    open(p("tail.bin"), "wb").write(img.tail)
    app_bin = lz_decompress(app_z, args.zip2006, args.wine)
    open(p("app.bin"), "wb").write(app_bin)
    print(f"app.z   {len(app_z)} bytes  -> app.bin {len(app_bin)} bytes "
          f"(base 0x{img.load_addr:08x}, entry 0x{img.entry:08x})")
    print(f"dsp.z   {len(img.dsp_container)} bytes")
    print(f"tail    {len(img.tail)} bytes")


def cmd_decompress(args) -> None:
    data = lz_decompress(open(args.stream, "rb").read(), args.zip2006, args.wine)
    open(args.output, "wb").write(data)
    print(f"wrote {args.output} ({len(data)} bytes)")


def cmd_compress(args) -> None:
    data = lz_compress(open(args.image, "rb").read(), args.zip2006, args.wine)
    open(args.output, "wb").write(data)
    print(f"wrote {args.output} ({len(data)} bytes)")


def build_image(img: Image, app: bytes, zip2006: str, wine: str) -> bytes:
    """Rebuild the update file around a (possibly patched) application image."""
    stream = lz_compress(app, zip2006, wine)
    body = bytearray()
    body += stream
    body += img.dsp_container                      # 0x34 header + DSP stream

    # rebuild header fields before computing the parity word
    hdr = bytearray(img.data[FILE_BASE:FILE_BASE + HDR])
    dsp_off = len(stream) + 0x34
    payload_len = HDR + len(body) + 4              # header + body + parity word
    struct.pack_into(">I", hdr, F_PAYLOAD_LEN, payload_len)
    struct.pack_into(">I", hdr, F_APP_STREAM_LEN, len(stream))
    struct.pack_into(">I", hdr, F_DSP_OFF, dsp_off)

    parity = block_checksum(bytes(hdr), bytes(body))
    payload = bytes(body) + struct.pack("<I", parity)

    # Preserve the per-image blob and its 0xff fill verbatim.  The blob sits
    # directly after the container, followed by 0xff padding up to the next
    # region; a grown container may consume that padding (the blob moves with
    # the container, which v23 proved harmless: it booted with the blob 92 bytes
    # earlier than stock).
    filler = bytes(img.data[img.payload_end:img.next_region_off])
    new = bytearray(img.data[0:FILE_BASE] + hdr + payload + filler)
    if len(new) > img.next_region_off:
        excess = len(new) - img.next_region_off
        if excess > len(filler) or set(filler[-excess:]) != {0xFF}:
            raise SystemExit(f"error: app container grew to 0x{len(new):x}, "
                             f"which overruns the next region at 0x{img.next_region_off:x}")
        del new[-excess:]
    new += b"\xff" * (img.next_region_off - len(new))
    new += img.tail

    print(f"stream   {img.app_stream_len} -> {len(stream)} bytes")
    print(f"payload  {img.payload_len} -> {payload_len} bytes "
          f"(parity 0x{parity:08x})")
    return bytes(new)


def cmd_repack(args) -> None:
    """Splice a patched application image back into the update file."""
    img = Image(args.image)
    app = open(args.app_image, "rb").read()
    if len(app) != 0x7DFB00:
        print(f"warning: application image is {len(app)} bytes "
              f"(stock is 8256256 / 0x7dfb00)", file=sys.stderr)
    new = build_image(img, app, args.zip2006, args.wine)
    open(args.output, "wb").write(new)
    print(f"output   {args.output} ({len(new)} bytes)")


def cmd_hook(args) -> None:
    """Plant a raw MIPS payload in the app image and redirect a code address to it."""
    img = Image(args.image)
    app = bytearray(open(args.app_image, "rb").read())
    payload = open(args.payload, "rb").read()
    load = img.load_addr
    target = args.at if args.at is not None else img.entry

    cave_off = args.cave - load
    if not 0 <= cave_off < len(app):
        raise SystemExit(f"error: cave 0x{args.cave:08x} is outside the image")
    if any(app[cave_off:cave_off + len(payload)]):
        raise SystemExit(f"error: cave 0x{args.cave:08x} is not empty; refusing to overwrite")
    # 'j' keeps the top nibble of the delay slot's PC, so both addresses must
    # live in the same 256 MiB region.
    if (target & 0xF0000000) != (args.cave & 0xF0000000):
        raise SystemExit(f"error: 0x{target:08x} and cave 0x{args.cave:08x} "
                         f"are in different 256 MiB regions")

    target_off = target - load
    if not 0 <= target_off <= len(app) - 8:
        raise SystemExit(f"error: hook target 0x{target:08x} is outside the image")
    jword = 0x08000000 | ((args.cave >> 2) & 0x03FFFFFF)   # j <cave>
    struct.pack_into("<II", app, target_off, jword, 0)      # j + nop
    app[cave_off:cave_off + len(payload)] = payload

    print(f"hook     0x{target:08x} -> j 0x{args.cave:08x}")
    print(f"payload  {len(payload)} bytes at 0x{args.cave:08x}")
    new = build_image(img, bytes(app), args.zip2006, args.wine)
    open(args.output, "wb").write(new)
    print(f"output   {args.output} ({len(new)} bytes)")


def cmd_spi(args) -> None:
    """Splice an update .bin into a full SPI dump, bypassing the USB updater."""
    dump = bytearray(open(args.dump, "rb").read())
    img = Image(args.image)
    start = FILE_BASE + FILE_TO_FLASH  # file 0x38 -> flash 0x10000
    n = img.next_region_off - FILE_BASE   # container + filler, up to 0x3d0000
    src = img.data[FILE_BASE:FILE_BASE + n]
    if start + n > len(dump):
        raise SystemExit("error: dump too small for the image region")
    dump[start:start + n] = src
    open(args.output, "wb").write(dump)
    print(f"spliced flash 0x{start:x}-0x{start + n:x} from {args.image}")
    print(f"output  {args.output} ({len(dump)} bytes)")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[1])
    ap.add_argument("--zip2006", default=os.environ.get("ZIP2006", "zip2006.exe"))
    ap.add_argument("--wine", default=os.environ.get("WINE", "wine"))
    sub = ap.add_subparsers(dest="cmd", required=True)

    p = sub.add_parser("info")
    p.add_argument("image")
    p.set_defaults(func=cmd_info)

    p = sub.add_parser("parity")
    p.add_argument("image")
    p.add_argument("--fix", metavar="OUTPUT",
                   help="write a copy with the parity word recomputed")
    p.set_defaults(func=cmd_parity)

    p = sub.add_parser("unpack")
    p.add_argument("image")
    p.add_argument("outdir")
    p.set_defaults(func=cmd_unpack)

    p = sub.add_parser("decompress")
    p.add_argument("stream")
    p.add_argument("output")
    p.set_defaults(func=cmd_decompress)

    p = sub.add_parser("compress")
    p.add_argument("image")
    p.add_argument("output")
    p.set_defaults(func=cmd_compress)

    p = sub.add_parser("spi")
    p.add_argument("dump", help="full SPI flash dump (read with the programmer)")
    p.add_argument("image", help="update .bin to splice in")
    p.add_argument("output", help="new full flash image to write back")
    p.set_defaults(func=cmd_spi)

    p = sub.add_parser("repack")
    p.add_argument("image", help="original update .bin")
    p.add_argument("app_image", help="patched decompressed app (0x7e0000 bytes)")
    p.add_argument("output", help="new update .bin")
    p.set_defaults(func=cmd_repack)

    p = sub.add_parser("hook")
    p.add_argument("image", help="original update .bin")
    p.add_argument("app_image", help="stock decompressed app (0x7e0000 bytes)")
    p.add_argument("payload", help="raw MIPS32 LE payload binary")
    p.add_argument("output", help="new update .bin")
    p.add_argument("--cave", type=lambda s: int(s, 0), default=0x80A67724,
                   help="virtual address of the zero-filled cave (default 0x80a67724)")
    p.add_argument("--at", type=lambda s: int(s, 0), default=None,
                   help="virtual address to redirect (default: the container entry point)")
    p.set_defaults(func=cmd_hook)

    args = ap.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
