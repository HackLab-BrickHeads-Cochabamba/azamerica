#!/usr/bin/env python3
"""Offline end-to-end test of the v27 load -> execute path.

Runs the resident loader's thread_entry with the real work/v27/probe.bin as the
payload, then enters the paint hook's call_payload with s0=base and s5=framecounter
and checks that the payload really executed (the probe word becomes 0xA5xxxxxx)
and returned cleanly to the hook's tail jump.
"""
import re
import struct
import subprocess
import zlib

from unicorn import Uc, UC_ARCH_MIPS, UC_MODE_MIPS32, UC_MODE_LITTLE_ENDIAN, UC_HOOK_CODE
from unicorn.mips_const import UC_MIPS_REG_SP, UC_MIPS_REG_GP, UC_MIPS_REG_V0, \
    UC_MIPS_REG_A0, UC_MIPS_REG_A1, UC_MIPS_REG_PC, UC_MIPS_REG_S0, UC_MIPS_REG_S5

ROOT = "/home/ale/project/azamerica"
CAVE = 0x80A67724
OBJ = "/tmp/v27/p.o"
BIN = "/tmp/v27/p.bin"
STACK = 0x00B08000
M32 = 0x1FFFFFFF
MALLOC_BASE = 0x00C00000
SESSION = 0x0BADF00D
HOOK_TAIL = 0x8051F780

text = subprocess.run(["llvm-objdump", "-t", OBJ], capture_output=True, text=True).stdout
syms = {}
for m in re.finditer(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 ([a-z0-9_]+)\n", text):
    syms[m.group(2)] = int(m.group(1), 16)
for n in ("thread_entry", "base", "tstage", "loaded", "entry", "session", "rcvd",
          "nchk", "psz", "chunk", "probe", "call_payload", "pn", "state"):
    assert n in syms, n

DATA = open(ROOT + "/work/v27/probe.bin", "rb").read()
crc = zlib.crc32(DATA) & 0xFFFFFFFF
CHUNK = 8
NCHUNK = (len(DATA) + CHUNK - 1) // CHUNK
PACKETS = []
for seq in range(NCHUNK):
    part = DATA[seq * CHUNK:(seq + 1) * CHUNK]
    PACKETS.append(struct.pack("<IIHHHHII", 0x3159504E, SESSION, seq, NCHUNK,
                               len(part), 0, len(DATA), crc) + part)

subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", OBJ, BIN], check=True)
raw = bytearray(open(BIN, "rb").read())
for i in range(0, len(raw) - 3, 4):
    w = struct.unpack_from("<I", raw, i)[0]
    if (w & 0xFC000000) == 0xBC000000 or w == 0x0000000F:   # cache / sync
        struct.pack_into("<I", raw, i, 0)

uc = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 | UC_MODE_LITTLE_ENDIAN)
uc.mem_map((CAVE & M32) & ~0xFFF, 0x3000)
uc.mem_write(CAVE & M32, bytes(raw))
uc.mem_map(0x00B00000, 0x10000)
uc.mem_map(0x005D4000, 0x1000)
uc.mem_map(0x0051F000, 0x1000)
uc.mem_map(0x00772000, 0x2000)
uc.mem_map(0x0076D000, 0x1000)
uc.mem_map(MALLOC_BASE, 0x20000)

jr_ra = b"\x08\x00\xe0\x03\x00\x00\x00\x00"
for b, size in ((0x005D4000, 0x1000), (0x0051F000, 0x1000),
                (0x00772000, 0x2000), (0x0076D000, 0x1000)):
    uc.mem_write(b, jr_ra * (size // 8))
uc.mem_write(0x0076D000, (0).to_bytes(4, "little") + b"\x00" * 0x20)

calls = {"recv": 0, "send": 0, "malloc": 0}
mem_next = [MALLOC_BASE]


def hook(uc, address, size, _):
    if address == 0x805D43C8:
        uc.reg_write(UC_MIPS_REG_V0, 3)
    elif address == 0x805D4458:
        uc.reg_write(UC_MIPS_REG_V0, 0)
    elif address == 0x8051F0A8:
        calls["malloc"] += 1
        p = mem_next[0]
        mem_next[0] += 0x1000
        uc.reg_write(UC_MIPS_REG_V0, p)
    elif address == 0x8051F0E8:
        uc.reg_write(UC_MIPS_REG_V0, 0)
    elif address == 0x80772D50:
        calls["recv"] += 1
        n = calls["recv"]
        if n <= NCHUNK:
            buf = uc.reg_read(UC_MIPS_REG_A1)
            pkt = PACKETS[n - 1]
            uc.mem_write(buf & M32, pkt)
            sp = uc.reg_read(UC_MIPS_REG_SP)
            sap = int.from_bytes(uc.mem_read((sp + 16) & M32, 4), "little")
            lenp = int.from_bytes(uc.mem_read((sp + 20) & M32, 4), "little")
            uc.mem_write(sap & M32, bytes([16, 2, 0x4E, 0x22]) +
                         bytes([192, 168, 1, 1]) + b"\x00" * 8)
            uc.mem_write(lenp & M32, (16).to_bytes(4, "little"))
            uc.reg_write(UC_MIPS_REG_V0, len(pkt))
        else:
            uc.emu_stop()
    elif address == 0x805D4528:
        calls["send"] += 1
        uc.reg_write(UC_MIPS_REG_V0, uc.reg_read(UC_MIPS_REG_A1))


uc.hook_add(UC_HOOK_CODE, hook)
uc.reg_write(UC_MIPS_REG_SP, STACK)
uc.reg_write(UC_MIPS_REG_GP, 0xDEADBEEF)
try:
    uc.emu_start(CAVE + syms["thread_entry"], 0, count=4000000)
except Exception as e:
    print("loader emulation ended:", e)


def word(name):
    return int.from_bytes(uc.mem_read((CAVE + syms[name]) & M32, 4), "little")


print("after load:", "stage=%d loaded=%d entry=%08X probe=%08X" %
      (word("tstage"), word("loaded"), word("entry"), word("probe")))
assert word("tstage") == 6 and word("loaded") == 1
assert word("entry") == CAVE + syms["payload"], hex(word("entry"))
assert word("probe") == word("entry"), hex(word("probe"))
assert bytes(uc.mem_read(word("entry") & M32, len(DATA))) == DATA

# --- now enter the paint hook's payload dispatch, as the app would ---
uc.reg_write(UC_MIPS_REG_SP, STACK)
uc.mem_write((CAVE + syms["pn"]) & M32, (0).to_bytes(4, "little"))
uc.mem_write((CAVE + syms["state"]) & M32, (0).to_bytes(4, "little"))
uc.reg_write(UC_MIPS_REG_S0, CAVE + syms["base"])
uc.reg_write(UC_MIPS_REG_S5, 0x2A)             # framecounter
try:
    uc.emu_start(CAVE + syms["call_payload"], HOOK_TAIL, count=200000)
except Exception as e:
    print("hook emulation ended:", e)
print("stopped at PC", hex(uc.reg_read(UC_MIPS_REG_PC)))
p = word("probe")
print("probe=%08X framecounter=%d state=%d" % (p, 0x2A, word("state")))
assert p == 0xA500002A, hex(p)
assert word("state") == 0
print("hook/payload test: ok")
