#!/usr/bin/env python3
"""Assemble s926_testprobe27.s for the exact v27 blob address.

Reads the 'probe' symbol out of the last v27 loader build (/tmp/v27/p.o),
substitutes it into the payload source, and emits work/v27/probe.bin.
"""
import os
import re
import subprocess
import sys

ROOT = "/home/ale/project/azamerica"
CAVE = 0x80A67724
OBJ = "/tmp/v27/p.o"
SRC = ROOT + "/s926_testprobe27.s"
OUT = ROOT + "/work/v27/probe.bin"
TMP = "/tmp/v27"

if not os.path.exists(OBJ):
    sys.exit("run work/v27/build.py first (missing %s)" % OBJ)

text = subprocess.run(["llvm-objdump", "-t", OBJ], capture_output=True, text=True).stdout
m = re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 probe\n", text)
if not m:
    sys.exit("probe symbol not found in loader object")
probe = CAVE + int(m.group(1), 16)
print("probe word at 0x%08x (blob+0x%x)" % (probe, int(m.group(1), 16)))

src = open(SRC).read().replace("@PROBE@", "0x%08x" % probe)
sp = os.path.join(TMP, "probe.s")
op = os.path.join(TMP, "probe.o")
bp = os.path.join(TMP, "probe.raw")
open(sp, "w").write(src)
subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32r2",
                "-filetype=obj", sp, "-o", op], check=True)
subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", op, bp], check=True)
raw = open(bp, "rb").read()
# pad to a whole number of words
if len(raw) % 4:
    raw += b"\x00" * (4 - len(raw) % 4)
open(OUT, "wb").write(raw)
print("wrote %s (%d bytes)" % (OUT, len(raw)))
dis = subprocess.run(["llvm-objdump", "-d", "--no-show-raw-insn", op],
                     capture_output=True, text=True).stdout
print(dis)
