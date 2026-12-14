#!/usr/bin/env python3
"""Offline test of s926_netloader27.s thread_entry.

Loads the cave at its real address, stubs the app calls, feeds one complete
one-chunk session and checks that it is reassembled, CRC-checked, marked loaded
and reported through the telemetry path.
"""
import re
import struct
import subprocess
import zlib

from unicorn import Uc, UC_ARCH_MIPS, UC_MODE_MIPS32, UC_MODE_LITTLE_ENDIAN, UC_HOOK_CODE
from unicorn.mips_const import UC_MIPS_REG_SP, UC_MIPS_REG_GP, UC_MIPS_REG_V0, \
    UC_MIPS_REG_A0, UC_MIPS_REG_A1, UC_MIPS_REG_A2, UC_MIPS_REG_PC

ROOT = "/home/ale/project/azamerica"
CAVE = 0x80A67724
OBJ = "/tmp/v27/p.o"
BIN = "/tmp/v27/p.bin"
STACK = 0x00B08000
M32 = 0x1FFFFFFF
MALLOC_BASE = 0x00C00000
SESSION = 0x12345678

text = subprocess.run(["llvm-objdump", "-t", OBJ], capture_output=True, text=True).stdout
syms = {}
for m in re.finditer(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 ([a-z0-9_]+)\n", text):
    syms[m.group(2)] = int(m.group(1), 16)
for n in ("thread_entry", "base", "tstage", "count", "ip", "dw", "gpval",
          "loaded", "entry", "session", "rcvd", "nchk", "psz", "chunk"):
    assert n in syms, n

subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", OBJ, BIN], check=True)
raw = bytearray(open(BIN, "rb").read())
print("payload", len(raw), "bytes; thread_entry blob+0x%x" % syms["thread_entry"])

# drop cache ops Unicorn may not model
patched = 0
for i in range(0, len(raw) - 3, 4):
    w = struct.unpack_from("<I", raw, i)[0]
    if (w & 0xFC000000) == 0xBC000000 or w == 0x0000000F:   # cache / sync
        struct.pack_into("<I", raw, i, 0)
        patched += 1
print("patched cache ops:", patched)

DATA = b"probe827"
crc = zlib.crc32(DATA) & 0xFFFFFFFF
hdr = struct.pack("<IIHHHHII", 0x3159504E, SESSION, 0, 1, len(DATA), 0,
                  len(DATA), crc)
PACKET = hdr + DATA

uc = Uc(UC_ARCH_MIPS, UC_MODE_MIPS32 | UC_MODE_LITTLE_ENDIAN)
uc.mem_map((CAVE & M32) & ~0xFFF, 0x3000)
uc.mem_write(CAVE & M32, bytes(raw))
uc.mem_map(0x00A00000, 0x1000)
uc.mem_map(0x00B00000, 0x10000)          # stack
uc.mem_map(0x005D4000, 0x1000)           # socket / bind
uc.mem_map(0x0051F000, 0x1000)           # malloc / free
uc.mem_map(0x00772000, 0x2000)           # recvfrom / sendto
uc.mem_map(0x0076D000, 0x1000)           # errno
uc.mem_map(MALLOC_BASE, 0x20000)         # staging + bitmap

jr_ra = b"\x08\x00\xe0\x03\x00\x00\x00\x00"
for base, size in ((0x005D4000, 0x1000), (0x0051F000, 0x1000),
                   (0x00772000, 0x2000), (0x0076D000, 0x1000)):
    uc.mem_write(base, jr_ra * (size // 8))
uc.mem_write(0x0076D000, (0x163).to_bytes(4, "little") + b"\x00" * 0x20)

calls = {"sock": 0, "bind": 0, "recv": 0, "send": 0, "malloc": 0, "free": 0}
tx = []
recv_buffers = []
mem_next = [MALLOC_BASE]


def code_hook(uc, address, size, _):
    if address == 0x805D43C8:
        calls["sock"] += 1
        uc.reg_write(UC_MIPS_REG_V0, 3)
    elif address == 0x805D4458:
        calls["bind"] += 1
        assert uc.reg_read(UC_MIPS_REG_A0) == 3
        assert uc.reg_read(UC_MIPS_REG_A1) == 20001
        uc.reg_write(UC_MIPS_REG_V0, 0)
    elif address == 0x8051F0A8:
        calls["malloc"] += 1
        p = mem_next[0]
        mem_next[0] += 0x1000
        uc.reg_write(UC_MIPS_REG_V0, p)
    elif address == 0x8051F0E8:
        calls["free"] += 1
        uc.reg_write(UC_MIPS_REG_V0, 0)
    elif address == 0x80772D50:
        # real recvfrom: (fd, buf, len, flags, from_ptr, fromlen_ptr)
        calls["recv"] += 1
        if calls["recv"] == 1:
            buf = uc.reg_read(UC_MIPS_REG_A1)
            buflen = uc.reg_read(UC_MIPS_REG_A2)
            assert buflen == 32, buflen
            recv_buffers.append(buf)
            uc.mem_write(buf & M32, PACKET)
            sp = uc.reg_read(UC_MIPS_REG_SP)
            sap = int.from_bytes(uc.mem_read((sp + 16) & M32, 4), "little")
            lenp = int.from_bytes(uc.mem_read((sp + 20) & M32, 4), "little")
            uc.mem_write(sap & M32, bytes([16, 2, 0x4E, 0x22]) +
                         bytes([192, 168, 1, 1]) + b"\x00" * 8)
            uc.mem_write(lenp & M32, (16).to_bytes(4, "little"))
            uc.reg_write(UC_MIPS_REG_V0, len(PACKET))
        else:
            uc.emu_stop()
    elif address == 0x805D4528:
        # vendor send helper: (fd, buf, len, flags, ip_value, port_value)
        calls["send"] += 1
        buf = uc.reg_read(UC_MIPS_REG_A1)
        n = uc.reg_read(UC_MIPS_REG_A2)
        sp = uc.reg_read(UC_MIPS_REG_SP)
        ip = int.from_bytes(uc.mem_read((sp + 16) & M32, 4), "little")
        port = int.from_bytes(uc.mem_read((sp + 20) & M32, 4), "little")
        sa = bytes([16, 2]) + struct.pack(">H", port & 0xFFFF) + \
            struct.pack(">I", ip)
        tx.append((sa, bytes(uc.mem_read(buf & M32, n))))
        uc.reg_write(UC_MIPS_REG_V0, n)


uc.hook_add(UC_HOOK_CODE, code_hook)
uc.mem_write((CAVE + syms["gpval"]) & M32, (0xDEADBEEF).to_bytes(4, "little"))
uc.reg_write(UC_MIPS_REG_SP, STACK)
uc.reg_write(UC_MIPS_REG_GP, 0xDEADBEEF)
print("starting emulation ...")
try:
    uc.emu_start(CAVE + syms["thread_entry"], 0, count=4000000)
except Exception as e:
    print("emulation ended:", e)
print("calls", calls)
print("stopped at PC", hex(uc.reg_read(UC_MIPS_REG_PC)),
      "t0=$8", hex(uc.reg_read(8)), "t1=$9", hex(uc.reg_read(9)),
      "a0", hex(uc.reg_read(UC_MIPS_REG_A0)),
      "a1", hex(uc.reg_read(UC_MIPS_REG_A1)))
assert calls["sock"] == 1 and calls["bind"] == 1, calls
assert calls["recv"] == 2, calls
assert calls["malloc"] == 2, calls
assert calls["send"] >= 2, calls


def word(name):
    return int.from_bytes(uc.mem_read((CAVE + syms[name]) & M32, 4), "little")


res = {n: word(n) for n in ("tstage", "count", "ip", "dw", "loaded", "entry",
                            "session", "rcvd", "nchk", "psz", "chunk",
                            "probe")}
print({k: "%08x" % v for k, v in res.items()})
assert res["tstage"] == 6, res
assert res["count"] == 1, res
assert res["loaded"] == 1, res
assert res["session"] == SESSION, res
assert res["rcvd"] == 1 and res["nchk"] == 1 and res["psz"] == len(DATA), res
assert res["chunk"] == 8, res
assert res["ip"] == 0xC0A80101, res
assert res["dw"] == 0x4E505931, res
# the payload is copied into the cave exec buffer, never run from heap
entry = res["entry"]
assert entry == CAVE + syms["payload"], hex(entry)
assert entry <= CAVE + 0x1c80 - len(DATA), hex(entry)
assert bytes(uc.mem_read(entry & M32, len(DATA))) == DATA
assert calls["free"] == 1, calls          # heap staging released after copy
probe_at_load = res["probe"]
assert probe_at_load == entry, hex(probe_at_load)
assert uc.reg_read(UC_MIPS_REG_GP) == 0xDEADBEEF

lastsa, last = tx[-1]
print("last telemetry sa", lastsa.hex(), "len", len(last))
assert lastsa[1] == 2 and lastsa[4:8] == bytes([192, 168, 1, 1]), lastsa
f = struct.unpack("<15I", last)
assert f[0] == 0x31524C4E and f[1] == 27, f
assert f[2] == 6 and f[13] == 1, f
assert f[10] == SESSION and f[11] == 1 and f[12] == 1, f
assert f[14] == entry, f       # telemetry reports the jump address until paint
print("task test: ok")
