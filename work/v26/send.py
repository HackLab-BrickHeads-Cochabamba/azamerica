#!/usr/bin/env python3
"""Send a payload to the S926 v26 netloader over UDP.

Usage: python3 work/v26/send.py <payload.bin> [host] [rounds]
"""
import socket, struct, zlib, sys, time, os

MAGIC = 0x3159504E
CHUNK = 1024
PORT = 20001
DEV = "enp70s0"

def main():
    if len(sys.argv) < 2:
        print("usage: send.py <payload.bin> [host] [rounds]")
        sys.exit(1)
    path = sys.argv[1]
    host = sys.argv[2] if len(sys.argv) > 2 else "192.168.1.51"
    rounds = int(sys.argv[3]) if len(sys.argv) > 3 else 8
    data = open(path, "rb").read()
    session = int.from_bytes(os.urandom(4), "little")
    crc = zlib.crc32(data) & 0xffffffff
    nchunks = (len(data) + CHUNK - 1) // CHUNK if data else 1
    if nchunks == 0:
        nchunks = 1
    print("payload %d bytes, %d chunks, crc %08x, session %08x" % (len(data), nchunks, crc, session))

    try:
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.setsockopt(socket.SOL_SOCKET, 25, (DEV + "\0").encode())  # SO_BINDTODEVICE
    except Exception as e:
        print("bind device failed:", e)
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.settimeout(1.0)

    for r in range(rounds):
        for seq in range(nchunks):
            off = seq * CHUNK
            chunk = data[off:off + CHUNK]
            hdr = struct.pack("<IIHHHHII", MAGIC, session, seq, nchunks,
                              len(chunk), 0, len(data), crc)
            try:
                s.sendto(hdr + chunk, (host, PORT))
            except Exception as e:
                print("send failed:", e)
                sys.exit(1)
        print("round %d/%d sent" % (r + 1, rounds), flush=True)
        time.sleep(0.3)
    print("done")

if __name__ == "__main__":
    main()
