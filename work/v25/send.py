#!/usr/bin/env python3
"""Send probe datagrams to the S926 v25 netprobe.

Usage:
    python3 work/v25/send.py                 # 5 packets to 192.168.1.51:20001
    python3 work/v25/send.py 192.168.1.51 20  # 20 packets
    python3 work/v25/send.py --loop 1         # one packet per second, forever
    python3 work/v25/send.py --dev enp70s0    # pin the outgoing interface
    python3 work/v25/send.py --port 8526      # different destination port

Each datagram starts with the magic "NPY1" so the readout's D: field shows
4E505931 when the bytes are printed in wire order.

The socket is pinned to the wired NIC with SO_BINDTODEVICE.  Without that, a
down/misconfigured wired link lets the kernel route 192.168.1.51 out of the
Wi-Fi interface and the send "succeeds" while the box sees nothing.
"""

import socket
import sys
import time

PORT = 20001
SO_BINDTODEVICE = 25


def main(argv):
    host = "192.168.1.51"
    count = 5
    loop = False
    delay = 1.0
    dev = "enp70s0"
    port = PORT
    rest = []
    i = 0
    while i < len(argv):
        if argv[i] == "--loop":
            loop = True
            if i + 1 < len(argv):
                delay = float(argv[i + 1])
                i += 1
        elif argv[i] == "--dev":
            dev = argv[i + 1]
            i += 1
        elif argv[i] == "--port":
            port = int(argv[i + 1])
            i += 1
        else:
            rest.append(argv[i])
        i += 1
    if rest:
        host = rest[0]
    if len(rest) > 1:
        count = int(rest[1])

    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    if dev:
        try:
            s.setsockopt(socket.SOL_SOCKET, SO_BINDTODEVICE, dev.encode() + b"\0")
        except OSError as e:
            print("cannot pin socket to %s: %s" % (dev, e))
            return 1
    print("sending to %s:%d via %s" % (host, port, dev or "default route"))
    n = 0
    try:
        while loop or n < count:
            n += 1
            body = ("NPY1 probe %d" % n).encode()
            try:
                s.sendto(body, (host, port))
            except OSError as e:
                print("send %d failed: %s" % (n, e))
                print("hint: is the cable plugged in and the link up?")
                print("      sudo ip link set %s up ; ip -4 addr show %s" % (dev, dev))
                return 1
            print("sent %2d: %r" % (n, body))
            if loop or n < count:
                time.sleep(delay)
    except KeyboardInterrupt:
        pass
    finally:
        s.close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
