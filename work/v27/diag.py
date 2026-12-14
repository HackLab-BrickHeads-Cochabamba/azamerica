#!/usr/bin/env python3
"""Chunk-by-chunk diagnostic for the v27 loader.

Sends each chunk slowly, then a status query, so we can see whether the third
chunk is accepted, rejected, or accepted followed by a CRC failure.
"""
import os
import socket
import struct
import sys
import time
import zlib

MAGIC = 0x3159504E
TLM_MAGIC = 0x31524C4E
HOST = "192.168.1.51"
PORT = 20001
HOST_PORT = 20002
DEV = "enp70s0"
CHUNK = 8


def hdr(session, seq, nchunks, length, psize, crc):
    return struct.pack("<IIHHHHII", MAGIC, session, seq, nchunks,
                       length, 0, psize, crc)


def show(t):
    print("  stage=%d count=%d rv=%d err=0x%X rcvd=%d/%d loaded=%d "
          "session=%08X probe=%08X"
          % (t[2], t[3], t[4], t[5], t[11], t[12], t[13], t[10], t[14]),
          flush=True)


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else "work/v27/probe.bin"
    data = open(path, "rb").read()
    session = int.from_bytes(os.urandom(4), "little") or 1
    crc = zlib.crc32(data) & 0xFFFFFFFF
    n = (len(data) + CHUNK - 1) // CHUNK
    print("payload %d bytes, %d chunks, crc %08X, session %08X"
          % (len(data), n, crc, session))

    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, 25, (DEV + "\0").encode())
    s.bind(("0.0.0.0", HOST_PORT))
    s.settimeout(0.5)

    def query(tag):
        s.sendto(hdr(0, 0xFFFE, 0, 0, CHUNK, 0), (HOST, PORT))
        end = time.time() + 1.0
        while time.time() < end:
            try:
                d, _ = s.recvfrom(2048)
            except socket.timeout:
                break
            if len(d) >= 60 and struct.unpack_from("<I", d)[0] == TLM_MAGIC:
                f = struct.unpack("<15I", d[:60])
                print(tag, end=" ")
                show(f)
                return f
        print(tag, "no telemetry", flush=True)
        return None

    query("start")
    for rnd in range(12):
        for seq in range(n):
            off = seq * CHUNK
            part = data[off:off + CHUNK]
            s.sendto(hdr(session, seq, n, len(part), len(data), crc),
                     (HOST, PORT))
            time.sleep(0.15)
            query("round %d seq %d" % (rnd, seq))
            time.sleep(0.05)
        time.sleep(0.2)
    query("end")
    return 0


if __name__ == "__main__":
    sys.exit(main())
