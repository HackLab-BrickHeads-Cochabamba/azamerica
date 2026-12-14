#!/usr/bin/env python3
"""S926 v27/v28 netloader client: send a payload, receive telemetry.

The loader binds UDP 20001 on the box.  This client binds UDP 20002 locally and
sends from that same socket, so the loader's 56-byte telemetry datagrams come
straight back to us.

Usage:
    send.py --ping                       # query the loader, no payload
    send.py payload.bin                  # send a raw v27 payload (8-byte chunks)
    send.py payload.bin --chunk 4        # negotiate a smaller chunk size
    send.py renderer.bin --loader-version 28  # USB WAD renderer callback
    send.py payload.bin --rounds 100     # more retransmission rounds
    send.py payload.bin --fast           # no inter-packet pacing (may drop)

Telemetry layout (14 little-endian u32 words, followed by an optional probe):
    magic 'NLR1', version, stage, count, rv, errno, raw0, raw1,
    niter, chunk, session, rcvd, nchunks, loaded
"""
import argparse
import os
import socket
import struct
import sys
import time
import zlib

MAGIC = 0x3159504E          # 'NPY1' little-endian
TLM_MAGIC = 0x31524C4E      # 'NLR1'
SO_BINDTODEVICE = 25
BOX_PORT = 20001
HOST_PORT = 20002
DEFAULT_CHUNK = 8           # v27 forces 1..8 (24-byte header + data <= 32)
MAX_CHUNK = 8
MAX_PAYLOAD = 3200
V28_MAX_PAYLOAD = 4448

STAGES = {
    1: "entered", 2: "socket", 3: "bound/waiting",
    4: "recv error", 5: "datagram", 6: "loaded",
    7: "verifying crc", 8: "flushing caches", 9: "flushed",
    10: "reading USB WAD", 12: "USB seek test result",
    13: "FB Alpha result", 0x0BAF: "USB WAD read failed",
    0x0BAD: "socket/bind failed",
}


def word_bytes(w):
    return struct.pack(">I", w)


def decode_tlm(d):
    if len(d) < 56:
        return None
    f = struct.unpack("<15I", d[:60]) if len(d) >= 60 else \
        struct.unpack("<14I", d[:56]) + (None,)
    if f[0] != TLM_MAGIC:
        return None
    return {
        "ver": f[1], "stage": f[2], "count": f[3], "rv": f[4], "err": f[5],
        "raw0": f[6], "raw1": f[7], "niter": f[8], "chunk": f[9],
        "session": f[10], "rcvd": f[11], "nchunks": f[12], "loaded": f[13],
        "probe": f[14], "packet_size": len(d),
    }


def show_tlm(t):
    if t is None:
        return
    stage = STAGES.get(t["stage"], "0x%04X" % t["stage"])
    rv = t["rv"]
    rvs = "0x%08X" % rv
    if rv > 0x7FFFFFFF:
        rvs += " (-%d)" % (0x100000000 - rv)
    print("  TLM ver=%d stage=%d(%s) count=%d rv=%s err=0x%X bytes=%d"
          % (t["ver"], t["stage"], stage, t["count"], rvs, t["err"],
             t["packet_size"]))
    print("      raw0=%s raw1=%s niter=%d chunk=%d"
          % (word_bytes(t["raw0"]), word_bytes(t["raw1"]), t["niter"], t["chunk"]))
    probe = "absent" if t["probe"] is None else "%08X" % t["probe"]
    print("      session=%08X rcvd=%d/%d loaded=%d probe=%s"
          % (t["session"], t["rcvd"], t["nchunks"], t["loaded"], probe))


def describe_probe(p):
    """Map the loader probe word to what it proves (see report 9.87)."""
    if p >> 24 == 0xAA:
        stages = {
            1: "USB Doom loader task entered",
            2: "DOOM.ELF size rejected",
            3: "DOOM.ELF could not be opened",
            4: "DOOM.ELF buffer allocation failed",
            5: "short read while loading DOOM.ELF",
            6: "ELF validation or relocation failed",
            7: "Doom runtime heap allocation failed",
            8: "USB WAD pointer missing",
            9: "USB Doom task creation failed",
            10: "Doom entry reached (entry low16=0x%04X)" % (p & 0xffff),
            11: "Doom entry returned unexpectedly",
            12: "USB Doom task created",
        }
        return stages.get((p >> 16) & 0xff, "USB ELF probe stage %d detail 0x%04X"
                          % ((p >> 16) & 0xff, p & 0xffff))
    if p == 0:
        return "no payload loaded"
    if p == 0x0BAC0002:
        return "renderer found no usable E1M1 view in the WAD"
    if p == 0x0BAC0003:
        return "USB probe received an invalid IWAD header or directory"
    top = p >> 24
    if top == 0xA5:
        return "payload executed, frame %d" % (p & 0xFFFF)
    if top == 0xA6:
        return ("panel queue head=%X class=%X event=%04X"
                % ((p >> 20) & 15, (p >> 16) & 15, p & 0xFFFF))
    if top == 0xA7:
        return "last IR sample=%06X" % (p & 0xFFFFFF)
    if top == 0xA8:
        return "remote camera yaw offset=%d degrees" % (((p >> 16) & 7) * 45)
    if top == 0xDD:
        return "paint hook reached the call, payload did not run"
    if (p >> 16) == 0x0BAD:
        return "payload too large for the exec buffer (%d bytes)" % (p & 0xFFFF)
    return "jump address only: no paint has dispatched it yet"


def make_header(session, seq, nchunks, length, payload_size, crc):
    return struct.pack("<IIHHHHII", MAGIC, session, seq, nchunks,
                       length, 0, payload_size, crc)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("payload", nargs="?")
    ap.add_argument("--host", default="192.168.1.51")
    ap.add_argument("--port", type=int, default=BOX_PORT)
    ap.add_argument("--host-port", type=int, default=HOST_PORT)
    ap.add_argument("--dev", default="enp70s0")
    ap.add_argument("--chunk", type=int, default=DEFAULT_CHUNK)
    ap.add_argument("--rounds", type=int, default=30)
    ap.add_argument("--loader-version", type=int, choices=(27, 28), default=27)
    ap.add_argument("--pace", type=float, default=0.002,
                    help="seconds between datagrams (0 = fast)")
    ap.add_argument("--ping", action="store_true", help="query status only")
    ap.add_argument("--wait", type=float,
                    help="seconds to listen after each round (v27: 1.5, v28: 10)")
    ap.add_argument("--fast", action="store_true")
    args = ap.parse_args()

    if not args.ping and not args.payload:
        ap.error("payload file required (or use --ping)")

    if not args.ping:
        capacity = V28_MAX_PAYLOAD if args.loader_version == 28 else MAX_PAYLOAD
        try:
            with open(args.payload, "rb") as payload:
                data = payload.read(capacity + 1)
        except OSError as exc:
            ap.error(str(exc))
        if not 4 <= len(data) <= capacity:
            ap.error(f"v{args.loader_version} needs a raw MIPS payload of "
                     f"4–{capacity} bytes. Firmware images cannot be sent as payloads.")

    chunk = max(1, min(MAX_CHUNK, args.chunk))
    pace = 0.0 if args.fast else max(0.0, args.pace)
    wait = args.wait if args.wait is not None else (10 if args.loader_version == 28 else 1.5)

    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.setsockopt(socket.SOL_SOCKET, SO_BINDTODEVICE, args.dev.encode() + b"\0")
    except OSError as e:
        print("cannot pin socket to %s: %s" % (args.dev, e))
        return 1
    try:
        s.bind(("0.0.0.0", args.host_port))
    except OSError as e:
        print("cannot bind UDP %d: %s" % (args.host_port, e))
        return 1
    try:
        dst = (socket.gethostbyname(args.host), args.port)
    except OSError as exc:
        ap.error(str(exc))
    print("box %s:%d  host port %d  chunk %d" % (args.host, args.port,
                                                args.host_port, chunk))

    def drain(seconds, session=None):
        last = None
        end = time.monotonic() + seconds
        while (remaining := end - time.monotonic()) > 0:
            s.settimeout(remaining)
            try:
                d, peer = s.recvfrom(2048)
            except socket.timeout:
                break
            if peer[0] != dst[0]:
                continue
            t = decode_tlm(d)
            if t is not None:
                show_tlm(t)
                if session is not None and t["session"] == session and t["stage"] in (12, 13, 0x0BAF):
                    return t
                last = t
        return last

    def query(packet, attempts):
        for _ in range(attempts):
            s.sendto(packet, dst)
            reply = drain(0.4)
            if reply is not None:
                return reply
        # Older images ignore explicit controls once the initial unsolicited
        # replies end. One out of every 32 received datagrams still emits TLM.
        for _ in range(32):
            s.sendto(packet, dst)
            reply = drain(0.04)
            if reply is not None:
                return reply
        return None

    # 1. negotiate chunk size / ask for status.  The loader clamps the value
    #    and reports the chunk it actually uses, so adopt that.
    ctl = make_header(0, 0xFFFF if not args.ping else 0xFFFE, 0, 0, chunk, 0)
    t = query(ctl, 3)
    compatible = (t is not None and t["ver"] == args.loader_version
                  and 1 <= t["chunk"] <= MAX_CHUNK)
    if compatible:
        chunk = t["chunk"]
        print(f"v{t['ver']} telemetry received; loader chunk = {chunk}")
    if args.ping:
        if t is None:
            print("no telemetry: loader not running, wrong IP, or datagrams "
                  "larger than it can receive")
        elif not compatible:
            print(f"received v{t['ver']} telemetry with chunk {t['chunk']}; "
                  f"expected v{args.loader_version} with chunk 1–{MAX_CHUNK}")
        elif t["probe"] is not None and t["probe"] >> 24 in (0xA6, 0xA7, 0xA8, 0xA9, 0xAA):
            print(describe_probe(t["probe"]))
        return 0 if compatible else 2

    if not compatible:
        print(f"no compatible v{args.loader_version} telemetry; payload was not sent")
        return 2
    session = int.from_bytes(os.urandom(4), "little") or 1
    crc = zlib.crc32(data) & 0xFFFFFFFF
    nchunks = max(1, (len(data) + chunk - 1) // chunk)
    if nchunks > 0xFFFF:
        print("payload needs %d chunks > 65535; use a larger --chunk" % nchunks)
        return 1
    print("payload %d bytes, %d chunks of %d, crc %08X, session %08X"
          % (len(data), nchunks, chunk, crc, session))

    for r in range(args.rounds):
        for seq in range(nchunks):
            off = seq * chunk
            part = data[off:off + chunk]
            pkt = make_header(session, seq, nchunks, len(part), len(data), crc) + part
            s.sendto(pkt, dst)
            if pace:
                time.sleep(pace)
        t = drain(wait, session)
        if t is not None and t["session"] == session and t["stage"] == 13:
            result = t["probe"]
            if result is not None and result >> 16 == 0xAC07:
                print(f"FB Alpha ran 120 headless frames; checksum low word {result & 0xffff:04X}")
                return 0
            print("FB Alpha test failed" if result is None else
                  f"FB Alpha test failed: probe={result:08X}")
            return 4
        if t is not None and t["session"] == session and t["stage"] == 12:
            result = t["probe"]
            if result == 0xAB070004:
                print("USB seek test passed: all four 4 KiB reads matched")
                return 0
            if result is None:
                print("USB seek result was missing its probe word")
            else:
                print(f"USB seek test failed: probe={result:08X}")
            return 4
        if t is not None and t["session"] == session and t["stage"] == 0x0BAF:
            print("the box could not read DOOM.WAD from USB")
            return 4
        if t is not None and t["loaded"] and t["session"] == session:
            print("loaded: %d bytes on the box" % len(data))
            # Poll until the paint hook has had a chance to run the dispatch:
            # the loader sets probe=entry at load time, so an immediate read
            # shows the jump address, not the payload's own marker.
            probe = None
            for _ in range(8):
                t2 = query(make_header(0, 0xFFFE, 0, 0, chunk, 0), 1)
                if t2 is not None:
                    probe = t2["probe"]
                if args.loader_version == 28 and probe is not None:
                    if probe >> 24 in (0xA5, 0xA6, 0xA7, 0xA8) or probe >> 16 == 0x0BAC:
                        break
                elif probe is not None and (probe >> 24) not in (0x00, 0x80):
                    break
            if probe is not None:
                print("probe=%08X (%s)" % (probe, describe_probe(probe)))
            if args.loader_version == 28 and (probe is None or probe >> 24 not in (0xA5, 0xA6, 0xA7, 0xA8)):
                if probe is None:
                    print(f"no status reply after load; last load telemetry probe={t['probe']:08X}"
                          if t["probe"] is not None else "no status reply after load")
                print("v28 draw completion was not confirmed")
                return 4
            return 0
        print("round %d/%d sent" % (r + 1, args.rounds), flush=True)
    if t is not None:
        print("not loaded yet (last telemetry above)")
    else:
        print("sent %d rounds, no telemetry" % args.rounds)
    return 3


if __name__ == "__main__":
    sys.exit(main())
