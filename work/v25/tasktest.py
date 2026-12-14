#!/usr/bin/env python3
"""Offline test of s926_netprobe25.s thread_entry.

The payload is loaded at its real cave address; the three app functions it
calls are replaced by one-instruction stubs that set $v0.  recvfrom is emulated
to return one datagram from 192.168.1.1 with body "NPY1 probe 1".  The test
then checks the words the hook would draw: tstage=5, count=1,
ip=0xC0A80101, dw=0x4E505931.
"""

import re
import subprocess
import sys

from unicorn import Uc, UC_ARCH_MIPS, UC_MODE_MIPS32, UC_MODE_LITTLE_ENDIAN
from unicorn.mips_const import UC_MIPS_REG_GP, UC_MIPS_REG_SP, UC_MIPS_REG_V0, \
    UC_MIPS_REG_A0, UC_MIPS_REG_A1, UC_MIPS_REG_RA
from unicorn import UC_HOOK_CODE

ROOT = "/home/ale/project/azamerica"
CAVE = 0x80A67724
OBJ = "/tmp/v25/p.o"
STACK = 0x80B08000
M32 = 0x1FFFFFFF

text = subprocess.run(["llvm-objdump", "-t", OBJ], capture_output=True, text=True).stdout
syms = {}
for m in re.finditer(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 ([a-z0-9_]+)\n", text):
    syms[m.group(2)] = int(m.group(1), 16)
for n in ("thread_entry", "tstage", "count", "ip", "dw", "gpval"):
    assert n in syms, n

BIN = "/tmp/v25/p.bin"
subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", OBJ, BIN], check=True)
raw = open(BIN, "rb").read()
print("payload", len(raw), "bytes; thread_entry blob+0x%x" % syms["thread_entry"])

uc = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 | UC_MODE_LITTLE_ENDIAN)
uc.mem_map((CAVE & M32) & ~0xFFF, 0x3000)
uc.mem_write(CAVE & M32, raw)
uc.mem_map(0x00B00000, 0x10000)            # stack
uc.mem_map(0x005D4000, 0x1000)             # net_socket / net_bind_any stubs
uc.mem_map(0x00772000, 0x1000)             # recvfrom stub
jr_ra = b"\x08\x00\xe0\x03\x00\x00\x00\x00"
uc.mem_write(0x005D4000, jr_ra * 0x200)
uc.mem_write(0x00772000, jr_ra * 0x200)

calls = {"recv": 0, "sock": 0, "bind": 0}


def code_hook(uc, address, size, _):
    if address == 0x805D43C8:
        calls["sock"] += 1
        uc.reg_write(UC_MIPS_REG_V0, 3)
    elif address == 0x805D4458:
        calls["bind"] += 1
        if uc.reg_read(UC_MIPS_REG_A0) != 3 or uc.reg_read(UC_MIPS_REG_A1) != 20001:
            raise AssertionError("bind(fd=%d, port=%d)" % (uc.reg_read(UC_MIPS_REG_A0), uc.reg_read(UC_MIPS_REG_A1)))
        uc.reg_write(UC_MIPS_REG_V0, 0)
    elif address == 0x80772BD0:
        calls["recv"] += 1
        if calls["recv"] == 1:
            buf = uc.reg_read(UC_MIPS_REG_A1)
            body = b"NPY1 probe 1"
            uc.mem_write(buf & M32, body)
            sp = uc.reg_read(UC_MIPS_REG_SP)
            fromp = int.from_bytes(uc.mem_read((sp + 16) & M32, 4), "little")
            sa = bytes([0, 2, 0x4E, 0x21, 192, 168, 1, 1]) + b"\x00" * 8
            uc.mem_write(fromp & M32, sa)
            uc.reg_write(UC_MIPS_REG_V0, len(body))
        else:
            uc.emu_stop()


uc.hook_add(UC_HOOK_CODE, code_hook)
uc.mem_write((CAVE + syms["gpval"]) & M32, (0xDEADBEEF).to_bytes(4, "little"))
uc.reg_write(UC_MIPS_REG_SP, STACK)
uc.reg_write(UC_MIPS_REG_GP, 0xDEADBEEF)
start = CAVE + syms["thread_entry"]
try:
    uc.emu_start(start, 0, count=200000)
except Exception as e:
    print("emulation ended:", e)
print("calls", calls)
assert calls["sock"] == 1 and calls["bind"] == 1 and calls["recv"] >= 2, calls


def word(name):
    return int.from_bytes(uc.mem_read((CAVE + syms[name]) & M32, 4), "little")


res = {n: word(n) for n in ("tstage", "count", "ip", "dw")}
print({k: "%08x" % v for k, v in res.items()})
assert res["tstage"] == 5, res
assert res["count"] == 1, res
assert res["ip"] == 0xC0A80101, res
assert res["dw"] == 0x4E505931, res
assert uc.reg_read(UC_MIPS_REG_GP) == 0xDEADBEEF
print("task test: ok")
