#!/usr/bin/env python3
"""Passively listen for v27 telemetry on UDP 20002.

Run while powering the box on: the loader sends a heartbeat roughly once a
second once it binds, and a startup packet as soon as it reaches T:3, so this
proves boot/bind without sending anything from the host.
"""
import argparse
import socket
import struct
import sys
import time

TLM_MAGIC = 0x31524C4E
SO_BINDTODEVICE = 25

STAGES = {
    1: "entered", 2: "socket", 3: "bound/waiting", 4: "recv error",
    5: "datagram", 6: "loaded", 0x0BAD: "socket/bind failed",
}


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dev", default="enp70s0")
    ap.add_argument("--port", type=int, default=20002)
    ap.add_argument("--count", type=int, default=5, help="exit after N packets")
    ap.add_argument("--timeout", type=float, default=120.0)
    args = ap.parse_args()

    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.setsockopt(socket.SOL_SOCKET, SO_BINDTODEVICE, args.dev.encode() + b"\0")
    except OSError as e:
        print("cannot pin to %s: %s" % (args.dev, e))
        return 1
    s.bind(("0.0.0.0", args.port))
    s.settimeout(0.5)
    print("listening on udp/%d via %s (need %d packets, %.0fs)"
          % (args.port, args.dev, args.count, args.timeout), flush=True)

    start = time.time()
    got = 0
    while got < args.count and time.time() - start < args.timeout:
        try:
            d, src = s.recvfrom(2048)
        except socket.timeout:
            continue
        if len(d) < 56:
            print("short packet %d from %s" % (len(d), src), flush=True)
            continue
        f = struct.unpack("<15I" if len(d) >= 60 else "<14I", d[:60] if len(d) >= 60 else d[:56])
        if f[0] != TLM_MAGIC:
            print("foreign packet from %s: %s" % (src, d[:16].hex()), flush=True)
            continue
        got += 1
        probe = f[14] if len(f) > 14 else 0
        print("%7.2fs from %s  ver=%d T=%d(%s) N=%d rv=%d(%08X) err=%d "
              "raw0=%08X chunk=%d session=%08X rcvd=%d/%d L=%d probe=%08X"
              % (time.time() - start, src[0], f[1], f[2],
                 STAGES.get(f[2], "?"), f[3], f[4], f[4], f[5], f[6], f[9],
                 f[10], f[11], f[12], f[13], probe), flush=True)
    if not got:
        print("no telemetry received", flush=True)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
