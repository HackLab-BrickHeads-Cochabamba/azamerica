import argparse
import sys, struct, hashlib, subprocess, re, os
sys.path.insert(0, "/home/ale/project/azamerica")
import s926fw

parser = argparse.ArgumentParser()
parser.add_argument("phase", nargs="?", type=int, default=0)
mode = parser.add_mutually_exclusive_group()
mode.add_argument("--wireframe", action="store_true")
mode.add_argument("--first-person", action="store_true")
parser.add_argument("--assemble-only", action="store_true")
args = parser.parse_args()
variant = ("wadfirstperson24" if args.first_person else
           "wadwireframe24" if args.wireframe else "wadframe24")

ROOT  = "/home/ale/project/azamerica"
APP   = ROOT + "/work/v235_app.bin"
SRC   = ROOT + "/AZ_S926_V2.35_UP_20-01-2024.bin"
SRC_S = ROOT + "/s926_wadframe24.s"
OUT   = ROOT + "/AZ_S926_V2.35_" + variant + ".bin"
LOAD  = 0x802B0000
CAVE  = 0x80A67724          # start of the proven 7,296-byte zero run
CAVE_END = 0x80A693A4
PAINT_HOOK = 0x8051F770
# The next region starts at file 0x3C0038 and is preceded by the per-image blob
# (256 B) plus 0xff padding; a grown container consumes that padding, so the
# stream may reach stock (3,267,424) + 129,660 - 256 = 3,396,828 bytes.
LIMIT = 3396828
TMP = ("/tmp/v24-first-person" if args.first_person else
       "/tmp/v24-wireframe" if args.wireframe else "/tmp/v24")

os.makedirs(TMP, exist_ok=True)
src_text = open(SRC_S).read()
stock = open(APP, "rb").read()

SYMS = ("_start", "thread_entry", "draw_status", "putfield_n", "base", "sync",
        "chkptr", "paint_titlepic")
WORDS = ("want", "drawn", "tstage", "fsize", "fbuf", "fxor", "okn", "okd",
         "attempts", "ready", "numl", "infotab", "dirxor", "paloff",
         "titoff", "palptr", "palxor", "titptr")

if args.wireframe or args.first_person:
    obj = TMP + "/wireframe.o"
    code = TMP + "/wireframe.bin"
    defines = ["-DWAD_FIRST_PERSON"] if args.first_person else []
    subprocess.run(["clang", "--target=mipsel-none-elf", "-march=mips32",
                    "-fPIC", "-fno-jump-tables", "-ffreestanding",
                    "-Oz" if args.first_person else "-Os",
                    "-Wall", "-Wextra", "-Werror", *defines, "-c",
                    ROOT + "/work/v24/wireframe.c", "-o", obj], check=True)
    relocations = subprocess.check_output(["llvm-objdump", "-r", obj], text=True)
    if "RELOCATION RECORDS FOR [.text]" in relocations:
        raise SystemExit("wireframe text contains relocations")
    subprocess.run(["llvm-objcopy", "-O", "binary", "--only-section=.text",
                    obj, code], check=True)
    src_text = (".equ WAD_WIREFRAME, 1\n" + src_text +
                f'\n.text\n.balign 4\npaint_wireframe:\n.incbin "{code}"\n')
    SYMS += ("paint_wireframe",)


def build(k):
    text = re.sub(r"    \.rept\s+12\n    addiu   \$zero, \$zero, 0\n    \.endr\n",
                  ("    .rept   %d\n    addiu   $zero, $zero, 0\n    .endr\n" % k) if k else "",
                  src_text)
    sp = os.path.join(TMP, "p.s")
    op = os.path.join(TMP, "p.o")
    bp = os.path.join(TMP, "p.bin")
    open(sp, "w").write(text)
    subprocess.run(["llvm-mc", "-triple=mipsel", "-mcpu=mips32", "-filetype=obj", sp, "-o", op], check=True)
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
        assert syms[n] % 4 == 0, "%s not word aligned (0x%x): unaligned lw = Address Error" % (n, syms[n])
    app = bytearray(stock)
    off = CAVE - LOAD
    assert CAVE + len(pay) <= CAVE_END, "payload %d does not fit cave" % len(pay)
    assert all(b == 0 for b in stock[off:CAVE_END - LOAD]), "cave not zero"
    app[off:off + len(pay)] = pay

    def jw(d):
        return 0x08000000 | ((d >> 2) & 0x03FFFFFF)

    struct.pack_into("<II", app, PAINT_HOOK - LOAD, jw(CAVE + syms["_start"]), 0)
    return pay, bytes(app), syms


if args.assemble_only:
    pay, _, syms = build(args.phase)
    print("assembled %d bytes in %s/p.bin" % (len(pay), TMP))
    for name, offset in syms.items():
        print("%s 0x%08x" % (name, CAVE + offset))
    sys.exit(0)

print("sweeping LZ byte phase ...")
best = None
# the byte phase was needed to squeeze v22/v23 under the stock stream length;
# v24 has the real container limit and ~129 KB of headroom, so k=0 is enough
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

# exact diff audit: hook + cave only
diff = [i for i in range(0, len(app), 4) if app[i:i + 4] != stock[i:i + 4]]
bad = [i + LOAD for i in diff
       if not (PAINT_HOOK <= i + LOAD < PAINT_HOOK + 8
               or CAVE <= i + LOAD < CAVE + len(pay))]
print("app diff words", len(diff), "outside hooks/payload", len(bad), [hex(x) for x in bad[:8]])
assert not bad

# verify every jal/j in the payload points at a real app address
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

# every jalr must target a label inside this payload
jalrs = re.findall(r"addiu\s+\$t9, \$s0, ([a-z0-9_]+)-base", src_text)
missing = [n for n in set(jalrs) if n not in syms]
assert not missing, "jalr labels missing from symbol table: %s" % missing
print("jalr local targets ok:", len(set(jalrs)))

# SPI image
spi_out = ROOT + "/W25Q64FV_az_america_s926_" + variant.upper() + ".bin"
dump = bytearray(open(ROOT + "/W25Q64FV_az_america_s926.bin", "rb").read())
start = s926fw.FILE_BASE + s926fw.FILE_TO_FLASH
nbytes = new.next_region_off - s926fw.FILE_BASE
assert start + nbytes <= len(dump)
dump[start:start + nbytes] = new.data[s926fw.FILE_BASE:s926fw.FILE_BASE + nbytes]
open(spi_out, "wb").write(dump)
print("wrote", spi_out, len(dump), hashlib.sha256(dump).hexdigest())
