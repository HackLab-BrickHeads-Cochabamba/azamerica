import argparse
import sys, struct, hashlib, subprocess, re, os
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

parser = argparse.ArgumentParser()
parser.add_argument("phase", nargs="?", type=int, default=0)
parser.add_argument("--usb-renderer", action="store_true")
parser.add_argument("--fba-network", action="store_true")
parser.add_argument("--usb-seek-test", action="store_true")
parser.add_argument("--assemble-only", action="store_true")
args = parser.parse_args()
if args.usb_seek_test and not args.usb_renderer:
    parser.error("--usb-seek-test requires --usb-renderer")
if args.fba_network and (not args.usb_renderer or args.usb_seek_test):
    parser.error("--fba-network requires --usb-renderer and excludes --usb-seek-test")
V = "28" if args.usb_renderer else "27"
variant = V + ("_fba" if args.fba_network else "_usbseek" if args.usb_seek_test else "")

ROOT  = "/home/ale/project/azamerica"
APP   = ROOT + "/work/v235_app.bin"
SRC   = ROOT + "/AZ_S926_V2.35_UP_20-01-2024.bin"
SRC_S = ROOT + "/s926_netloader27.s"
OUT   = ROOT + "/AZ_S926_V2.35_netloader" + variant + ".bin"
LOAD  = 0x802B0000
CAVE  = 0x80A67724
CAVE_END = 0x80A693A4
PAINT_HOOK = 0x8051F770
LIMIT = 3396828
TMP = "/tmp/v" + variant

os.makedirs(TMP, exist_ok=True)
src_text = open(SRC_S).read()
stock = open(APP, "rb").read()

SYMS = ("_start", "thread_entry", "draw_status", "putfield_n", "base",
        "crc32_fn", "flush_fn", "send_status", "payload")
WORDS = ("state", "counter", "pn", "qcount", "tries", "tcb", "gpval",
         "tstage", "count", "ip", "dw", "niter", "rv", "port",
         "session", "nchk", "rcvd", "staging", "bitmap", "psz", "crcexp",
         "entry", "loaded", "chunk", "nrecv", "terr", "lasterr",
         "raw0", "raw1", "idle", "probe", "sa_len", "peer_sa", "host_sa", "tbuf")

if args.usb_renderer:
    src_text = ".equ USB_RENDERER, 1\n" + src_text
    SYMS = tuple(name for name in SYMS if name != "payload") + ("load_usb_wad",)
    WORDS += ("wad_buffer", "wad_size")

if args.fba_network:
    src_text = ".equ FBA_NETWORK, 1\n" + src_text

if args.usb_seek_test:
    src_text = ".equ USB_SEEK_TEST, 1\n" + src_text
    SYMS += ("usb_seek_test",)

def build(k):
    text = re.sub(r"    \.rept\s+12\n    addiu   \$zero, \$zero, 0\n    \.endr\n",
                  ("    .rept   %d\n    addiu   $zero, $zero, 0\n    .endr\n" % k) if k else "",
                  src_text)
    sp = os.path.join(TMP, "p.s")
    op = os.path.join(TMP, "p.o")
    bp = os.path.join(TMP, "p.bin")
    open(sp, "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32r2", "-filetype=obj",
                    "-I", ROOT + "/work/v27", sp, "-o", op], check=True)
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text", op, bp], check=True)
    pay = open(bp, "rb").read()
    t = subprocess.run(["llvm-objdump", "-t", op], capture_output=True, text=True).stdout
    syms = {}
    for n in SYMS + WORDS:
        m = re.search(r"([0-9a-f]{8}) (?:l|g)\s+\.text\s+00000000 " + n + r"\n", t)
        if not m:
            raise SystemExit("missing symbol " + n)
        syms[n] = int(m.group(1), 16)
    for n in WORDS:
        assert syms[n] % 4 == 0, "%s not word aligned (0x%x)" % (n, syms[n])
    app = bytearray(stock)
    off = CAVE - LOAD
    assert CAVE + len(pay) <= CAVE_END, "payload %d does not fit cave (end %x)" % (len(pay), CAVE+len(pay))
    assert all(b == 0 for b in stock[off:CAVE_END - LOAD]), "cave not zero"
    if args.usb_renderer:
        match = re.search(r"([0-9a-f]{8}) l\s+\*ABS\*\s+00000000 payload\n", t)
        assert match and int(match.group(1), 16) == 0x80A85E60
        start, end = 0x80A85E60 - LOAD, 0x80A86FC0 - LOAD
        assert end - start == 4448 and not any(stock[start:end]), "payload slot not zero"
    app[off:off + len(pay)] = pay

    def jw(d):
        return 0x08000000 | ((d >> 2) & 0x03FFFFFF)

    struct.pack_into("<II", app, PAINT_HOOK - LOAD, jw(CAVE + syms["_start"]), 0)
    return pay, bytes(app), syms

if args.assemble_only:
    pay, _, syms = build(args.phase)
    print("assembled v%s: %d bytes in %s/p.bin" % (V, len(pay), TMP))
    sys.exit(0)

print("sweeping LZ byte phase ...")
best = None
ks = [args.phase]
for k in ks:
    pay, app, syms = build(k)
    stream = s926fw.lz_compress(app, "zip2006.exe", "wine")
    margin = LIMIT - len(stream)
    print("k=%2d payload=%4d stream=%7d margin=%+d" % (k, len(pay), len(stream), margin), flush=True)
    if len(ks) == 1:
        if margin < 0:
            raise SystemExit("k=%d does not fit (margin %d)" % (k, margin))
        best = (k, margin, pay, app, syms)
    elif margin >= 0 and (best is None or margin > best[1]):
        best = (k, margin, pay, app, syms)

if best is None:
    raise SystemExit("no feasible byte phase")

k, margin, pay, app, syms = best
print("\nchosen k=%d margin=%d payload=%d" % (k, margin, len(pay)))
for n in SYMS:
    print("%-12s blob+0x%03x -> 0x%08x" % (n, syms[n], CAVE + syms[n]))

img = s926fw.Image(SRC)
print("source parity stored %08x computed %08x stream %d" %
      (img.stored_parity, img.computed_parity, len(img.app_stream)))
out = s926fw.build_image(img, app, "zip2006.exe", "wine")
open(OUT, "wb").write(out)
print("wrote", OUT, len(out), hashlib.sha256(out).hexdigest())

new = s926fw.Image(OUT)
print("new stream", len(new.app_stream), "limit", LIMIT,
      "headroom", LIMIT - len(new.app_stream))
print("parity stored %08x computed %08x" % (new.stored_parity, new.computed_parity))

dec = s926fw.lz_decompress(new.app_stream, "zip2006.exe", "wine")
assert dec == bytes(app), "round-trip mismatch"
print("round-trip: ok")

diff = [i for i in range(0, len(app), 4) if app[i:i + 4] != stock[i:i + 4]]
bad = [i + LOAD for i in diff
       if not (PAINT_HOOK <= i + LOAD < PAINT_HOOK + 8
               or CAVE <= i + LOAD < CAVE + len(pay))]
print("app diff words", len(diff), "outside hooks/payload", len(bad), [hex(x) for x in bad[:8]])
assert not bad

pay, app, syms = build(k)
opi = os.path.join(TMP, "p.o")
dis = subprocess.run(["llvm-objdump", "-d", "--no-show-raw-insn", opi],
                     capture_output=True, text=True).stdout
jumps = []
for ln in dis.splitlines():
    m = re.match(r"\s*([0-9a-f]+):\s+(jal|j)\s+0x([0-9a-f]+)", ln)
    if m:
        bloba = int(m.group(1), 16)
        kind = m.group(2)
        want = int(m.group(3), 16) | 0x80000000
        assert want >= 0x80400000, "%s at blob+0x%x targets %08x (not an app address)" % (kind, bloba, want)
        pc = CAVE + bloba
        ins = struct.unpack_from("<I", pay, bloba)[0]
        got = ((pc + 4) & 0xF0000000) | ((ins & 0x03FFFFFF) << 2)
        assert (ins >> 26) == (3 if kind == "jal" else 2), "bad opcode at blob+0x%x" % bloba
        jumps.append((kind, bloba, want, got))
        assert got == want, "%s at blob+0x%x wants %08x encodes %08x" % (kind, bloba, want, got)
print("jump targets ok:", len(jumps))

jalrs = re.findall(r"addiu\s+\$t9, \$s0, ([a-z0-9_]+)-base", src_text)
if not args.usb_renderer:
    jalrs.remove("load_usb_wad")
if not args.usb_seek_test:
    jalrs.remove("usb_seek_test")
missing = [n for n in set(jalrs) if n not in syms]
assert not missing, "jalr labels missing from symbol table: %s" % missing
print("jalr local targets ok:", len(set(jalrs)))

spi_out = ROOT + "/W25Q64FV_az_america_s926_NETLOADER" + variant + ".bin"
dump = bytearray(open(ROOT + "/W25Q64FV_az_america_s926.bin", "rb").read())
start = s926fw.FILE_BASE + s926fw.FILE_TO_FLASH
nbytes = new.next_region_off - s926fw.FILE_BASE
assert start + nbytes <= len(dump)
dump[start:start + nbytes] = new.data[s926fw.FILE_BASE:s926fw.FILE_BASE + nbytes]
open(spi_out, "wb").write(dump)
print("wrote", spi_out, len(dump), hashlib.sha256(dump).hexdigest())
