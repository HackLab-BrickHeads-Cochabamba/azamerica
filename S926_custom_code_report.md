# Azamerica S926 — can it run custom code?

> ## Update — findings that supersede the "Short answer" and §1/§2/D below
>
> Work done after this report was written, against the same V2.35 `.bin`:
>
> 1. **The SoC is a Novatek NT78320.** The boot container at flash `0x2D70`
>    (the 28 KB `XDrz4` blob) decompresses to 64 KB of MIPS containing
>    `BootManager V1.8` and the source path string `spi/NT78320/spf_flash.c`.
>    It also prints a boot menu: `1. Upgrade Application with FUM`,
>    `2. Upgrade Application with Xmodem`, `3. Leave and Continue boot`,
>    `>> Load code from SPI...`.
> 2. **The application is not encrypted.** The high-entropy payload is
>    **LZMA**. The vendor tool `ZIP2006 <e|d>` (LZMA SDK — it prints
>    `SetDecoderProperties error` — plus an "address transform" for absolute
>    addresses) decompresses the APP1 stream to **8,256,256 bytes at
>    `0x802B0000`**, a plaintext MIPS32 little-endian image with all UI
>    strings intact. The tests in §1 (no XOR key, no ECB reuse, two-time-pad)
>    were correct as conducted but were measuring LZMA coder output, not a
>    cipher.
> 3. **No crypto work is needed.** `ZIP2006`'s compressor is deterministic and
>    bit-exact: re-compressing the decompressed image reproduces the stock
>    stream byte-for-byte, and a full no-op repack reproduces the stock `.bin`
>    byte-for-byte. So §2 D ("not viable: re-signing") is superseded — patching
>    the application and rebuilding the update image works today.
> 4. The 214 KB of "erased" space between the app payload and the resource
>    container, plus ~1.6 MB after it, is simply `0xFF` fill between 64 KiB
>    flash regions.
>
> Tooling: `s926fw.py` in this directory (`info` / `unpack` / `decompress` /
> `compress` / `repack`). Container header layout is documented in its
> docstring. Still unverified: whether the receiver's USB upgrade validates a
> modified image — see the remaining unknowns at the end of this section.
>
> ### Container header (update `.bin`, big-endian, starts at file offset `0x38`)
>
> | Off | Field | Value (V2.35) |
> |---|---|---|
> | `+0x00` | magic | `0x31415926` |
> | `+0x04` | id | `APP1NT78` |
> | `+0x14` | `payload_len` | `0x3A0584` |
> | `+0x18` | load address | `0x802B0000` |
> | `+0x1C` | entry | `0x802B01BC` |
> | `+0x24` | section name | `GzRo100a` |
> | `+0x3C` | `app_stream_len` | `0x31DB60` |
> | `+0x44` | DSP name | `AudioDSP` |
> | `+0x4C` | `dsp_digest` | `0x9E80884A` (algorithm unknown; covers the untouched DSP section) |
> | `+0x50` | `dsp_len` | `0x000829C8` |
> | `+0x54` | `dsp_off` | `0x0031DB94` |
> | `+0x58` | APP1 LZMA stream | `app_stream_len` bytes |
>
> The `.bin` maps to flash as `flash = file + 0xFFC8`, so it covers
> `0x010000`–`0x04D2000`: app container, resource container at `0x3D0000`,
> satellite DB at `0x470000`, second DB at `0x4D0000`. The 8 MB channel DB at
> `0x710000` is not in the update file.
>
> ### Remaining unknowns
> * Semantics of the `0x28` random bytes inside the payload, the `0xB0` random
>   blob after it, and `dsp_digest` at `+0x4C`. None are needed to repack, but a
>   hidden integrity check cannot be ruled out until the receiver is tested.
>
> ### E030 investigation (receiver rejects patched image)
>
> Flashing the patched image fails with `Failed!` and `E030` on the 7-segment
> display; the stock image flashes fine. Findings, all verified locally:
>
> 1. **The update `.bin` does not contain the bootloader.** The file maps to
>    flash as `flash = file + 0xFFC8`, so the `BootManager` at flash `0x2D70`
>    maps to file offset `-0xD258`. The `.bin` contains no `XDrz4`,
>    `BootManager` or `spf_flash` bytes at all. The `E030` producer can only be
>    reached from a **full SPI flash dump**, not from the update file.
> 2. **The application image has no container parser.** After decompressing the
>    APP1 stream (`work/v235_app.bin`, 8,256,256 bytes at `0x802B0000`) it was
>    searched exhaustively: no `APP1NT78`, `GzRo100a`, `FUM`, `Xmodem` or `9Z`
>    magic-check code exists anywhere in it. The only `0xE030` constant in the
>    image (`0x805F32C4`) is an entry in an ADC/gain calibration jump table
>    (its cases are scaled by a `/1000` reciprocal), not an error path. So the
>    USB/FUM upgrade, its container parsing and its error codes all live in the
>    bootloader, i.e. in the stage-1 blob at flash `0x2D70`.
>    Note: `E300`, `E030`, `D200`, ... are all members of that calibration table,
>    which makes them plausible 4-digit hex display codes for an unrelated
>    error enum in the bootloader.
> 3. **The `0x28` trailer and `0xB0` blob are almost certainly not digests.**
>    They contain no md5/sha1/sha256/sha512/crc32 of the APP1 stream, DSP
>    stream, DSP header+stream, payload, or container header (either byte order),
>    and they hold 36 distinct byte values in 40 and 128 in 176 - near-maximal
>    diversity, consistent with uninitialised memory in the vendor tool's buffer
>    rather than a stored hash. Treat the earlier suspicion of these fields as
>    disproved.
> 4. **`dsp_digest` (`+0x4C` = `0x9E80884A`) is not a plain checksum.** Not
>    `crc32`, `adler32`, sum-of-bytes, or sum of BE/LE u32 over the APP1 stream,
>    DSP stream, DSP header+stream or payload; not `CRC-32/BZIP2`, `/MPEG-2`,
>    `/POSIX`, `/JAMCRC` or `CRC-32C`; and not `crc32` of the *decompressed* DSP
>    (564,872 bytes, `crc32 = 0xD25549E2`), of the decompressed APP image, or of
>    the APP image padded to `0x7E0000`. Its coverage and algorithm remain open.
> 5. Stock Python `lzma` cannot decode the streams: brute-forcing 0x30 start
>    offsets x all 225 valid `lc/lp/pb` combinations yields only garbage, because
>    the vendor "address transform" pre-filter is mandatory. `zip2006.exe` is a
>    hard dependency for any decompression.
>
> 6. **Root cause: the container parity word (solved).** A full W25Q64 dump
>    (`W25Q64FV_az_america_s926.bin`) contains the stage-1 bootloader as a `9Z`
>    LZ image at flash `0x2D70`: 16-byte preamble `AFD78F30 / 1 / A0000010 /
>    0x6E30`, stream at `0x2D80`-`0x9BB0`. It decompresses to 64,056 bytes
>    linked at **`0x80000010`** and holds the entire verifier:
>    `spi/NT78320/spf_flash.c`, the header-type table `_EFB _APU __B1 __BM DRUN
>    APP1 APP2 FRAW DRAW`, and the messages `Check Magic Code fail!!`,
>    `Header Type Error!!`, `Attribute error!!` and `Image Parity Fail0x%08lX /
>    0x%08lX`.
>
>    The parity routine is at `0x80003760`: it XORs every 32-bit **little-endian**
>    word of a block and returns the accumulator. Its caller (`0x80003838`) runs
>    it over the container starting at the magic (`+0x00`) with length =
>    `payload_len` (`+0x14`), and reads the expected value at
>    `base + payload_len - 4`. So the rule is:
>
>    ```
>    parity = XOR over LE u32 words at file [0x38, 0x38 + payload_len - 4)
>    stored at                        file  0x38 + payload_len - 4
>    ```
>
>    Confirmed on the stock image: `payload_len = 0x3A0584`, slot at `0x3A05B8`,
>    stored `D12FE8EB` = computed `D12FE8EB`. Both earlier patched builds still
>    carried the *stock* `D12FE8EB` while their own computed parity was
>    `6F2E3EF9` / `CBB4D84B` - so `BootManager` printed "Image Parity Fail" and
>    the receiver showed `E030`. Beyond the magic, header type, the `0xAA55`
>    attribute word and this parity word, nothing else in the container is
>    validated.
>
>    `s926fw.py build_image()` already recomputes the parity; the two shipped
>    files simply predate that code, and their `payload_len` shrank while the
>    word was copied verbatim. `AZ_S926_V2.35_screen_FIXED.bin` is the rebuilt
>    image: `s926fw.py parity` reports OK, the LZ stream is unchanged, and it
>    differs from the rejected build by exactly the 4 parity bytes at
>    `0x3A01D0`.
>
> 7. **The parity fix was necessary but not sufficient.** The fixed image was
>    flashed and the receiver still answered `Failed!` / `E030`, so the parity
>    word is not the check that fails. `work/emu.py` (Unicorn + Capstone in
>    `work/venv`) runs the real BootManager code over the container copied to
>    `0x83B00000` and returns **1 (pass)** for both the stock and the patched
>    image: the magic check at `0x80003A38`, the
>    header-type/attribute/parity check at `0x80003848` and the entry/load check
>    at `0x80003E28` all accept it. (The loader image maps at `0x80000010`; its
>    header-type table at `0x8000C37C` and the front-panel segment table at
>    `0x8000CA54` are part of the image, so no `.data` copy is needed.)
>
>    The decompressed patched app is byte-identical to stock apart from the
>    intended 143 bytes (7-byte hook at `0x8064F0A8` + 216-byte payload in the
>    `0x80964240` cave), so no image-internal checksum is involved either.
>    `E030` is therefore produced by the **application-side USB upgrade path**
>    (its front-panel code builds `P100S%02X` / `P100T%02d` commands), not by the
>    bootloader verifier. The reliable way around it is to program the flash
>    directly:
>
>    ```
>    python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
>        AZ_S926_V2.35_screen_FIXED.bin W25Q64FV_az_america_s926_PATCHED.bin
>    minipro -p "W25Q64FV@SOIC8" -w W25Q64FV_az_america_s926_PATCHED.bin
>    ```
>
>    The result (8,388,608 bytes, SHA-256
>    `788a8db3f2d2056c67e3cc086d6506172503836f9307ca236088fd5043812c24`) keeps
>    the boot sector and everything from flash `0x3D0000` up byte-identical to
>    the dump, replaces only `0x10000`-`0x3D0000`, recomputes the parity inside
>    the flash copy (`0x6F2E3EF9`, verified), and decompresses back to the
>    patched image (hook word `08259090` = `j 0x80964240` present). The original
>    dump remains the restore image.
>
> 8. **Hardware result (2026-11-25).** That SPI image was written and the
>    receiver boots and works normally - but no `Hello World` appears. Since the
>    box shows no side effects at all, the text API `0x8064F0A8` is most likely
>    never reached by the live UI of this build (the 21 static call sites belong
>    to a UI module this model does not run); the injected payload is inert
>    rather than wrong. The USB path fails no matter what the file is called:
>    the progress bar stops at ~79 % of the file, and the app container block
>    ends at file `0x3C0038`, which is 78.8 % of 4,988,984 - so the app-side
>    updater fails its own post-read check. Immediately after the container
>    parity word there is an untouched 256-byte high-entropy block (stock file
>    `0x3A05BC`, starting `0873FD74 B614F380...`) that looks like a
>    signature/digest blob; the emulated bootloader never reads it, the app
>    updater probably does. Consequence: USB upgrade of any modified container
>    is a dead end, SPI programming is the route that works.
>
>    To separate "patched app is not running" from "hook target is wrong",
>    `AZ_S926_V2.35_hello.bin` (`W25Q64FV_az_america_s926_HELLO.bin`, SHA-256
>    `be0ae84461c15f1c624cae8a05c35d754b9a6a68753dac788cfff471391422ae`)
>    additionally replaces the firmware's *own* UI strings with `Hello World`
>    in EN/PT/ES - `0x8093652C` "Do you want to update software/database?",
>    `0x8093659C` "Do not Power off !", `0x809446F8` " deseja atualizar
>    software / banco de dados?", `0x80944778` "Atualizando dados ...",
>    `0x8094E9D5`, `0x8094EA50`, `0x8094EA81` (Spanish) and `0x809447AC`
>    "Nao desligue!" (PT, Latin-1). No code is involved in those edits, so if
>    the dialogs show `Hello World` the patched image is live and only the hook
>    address is wrong; if they still show the original texts, the running app
>    is not the one in the region we patch.

> ### Working files (regenerated after `/tmp` was wiped)
> * `work/v235_app.bin` - decompressed APP1 image, 8,256,256 bytes, base `0x802B0000`
> * `work/app.dis` - full MIPS32 LE disassembly of it
> * `work/dsp.bin` - decompressed AudioDSP image, 564,872 bytes
> * `work/app.z`, `work/dsp_container.bin` - extracted streams
> * `zip2006.exe` - vendor LZMA tool, must stay in the repo (Wine: `wine zip2006.exe d <in> <out>`)
> * Whether the USB/FUM upgrade path re-verifies anything, or the flash is only
>   writable via SPI programmer / the `BootManager` Xmodem menu.
> * Baud rate: the NT78320 serial block is at **`0xBD100000`** — TX data at
>   `+0x1C4` (word store, low byte) and status at `+0x1CC`, as used by the
>   plaintext stage-1 `putchar` at `0xBFC00518`. Stage-1 configures the port, so
>   a payload that runs after boot can just write bytes. The exact divisor and
>   therefore the baud rate is not yet decoded.
>
> ### Hello-world hook (built and verified in the container)
>
> `s926_payload.s` / `s926_payload.bin` (120 bytes) is planted in the zero-filled
> cave at `0x80A67724` and the app entry `0x802B01BC` is retargeted to it. It
> prints `[S926] custom code executed` over UART, then restores `$ra` and jumps
> to the original entry target `0xA03D3830`, preserving stock behaviour:
>
> ```
> python3 s926fw.py hook AZ_S926_V2.35_UP_20-01-2024.bin app.bin s926_payload.bin out.bin
> ```
>
> Verified by decompressing the rebuilt image: entry is `j 0x80a67724`, the
> payload matches the assembled bytes, and the message is present. **Not yet
> run on hardware.**
>
> ### On-screen text (HDMI) — the OSD renderer is in the app
>
> The application draws its UI with its own text engine, so text on the HDMI
> output does not have to be rendered from scratch:
>
> | Address | Role |
> |---|---|
> | `0x8064F0A8` | single-line text API used by 21 call sites |
> | `0x8064EB18` → `0x8064E898` | internal wrappers / glyph blitter |
> | `0x8064CAF0`,`0x8064CB08`,`0x8064CB10` | graphics-context getters |
> | `0x80617518` | called per draw, result passed in as arg 8 |
> | `0xBE180000` | display engine block (OSD plane is 720 lines) |
>
> Arguments of `0x8064F0A8`: `a0` = **x** (0..720, left edge of the string),
> `a1` = **y** (0..576, top edge), `a2` = pointer to a NUL-terminated string,
> `a3` = 0, then `0x10(sp)` = colour/attribute (`-1` or a struct field),
> `0x14(sp)` = 1, `0x18(sp)` = 1 or 2.
>
> #### The x/y order is now proven, not inferred
>
> The OSD coordinate space is **720 x 576**, and the clip bounds are hard-coded
> getters: `0x8064CAF8` returns `0x2D0` (720, width) and `0x8064CB00` returns
> `0x240` (576, height); `0x8064CAF0` returns 0 (x origin). The rect primitive
> `0x8062FB80(x, y, w, h)` clips `a0 + a2` against the 720 getter and `a1 + a3`
> against the 576 getter, which fixes `a1` as the vertical axis for rects.
>
> The argument order of the text API is then settled twice over:
>
> 1. Inside the chain, `a1` is the only value that reaches a scanline. In
>    `0x8064D1A0` (the glyph blit) `arg6` is loaded from the caller's `a1` and
>    folded into the row number handed to `0x8064CE30`
>    (`t6 = a1 + t8; a2 = t6 - t7`), while `a0` stays in the horizontal pen
>    path. `0x8064E898` passes the caller's `a0` through to the blitter's `a3`
>    and the caller's `a1` to its 5th argument, so the two never swap.
> 2. Centring callers do the arithmetic explicitly. The canonical sequence,
>    repeated at ~40 call sites, is
>
>    ```
>    jal 0x8064E698            ; v0 = text width
>    jal 0x8064F050            ; v0 = font height
>    subu t3, boxW, textWidth
>    subu t5, boxH, fontHeight
>    sra  a2, t3, 1            ; horizontal offset
>    sra  a3, t5, 1            ; vertical offset
>    addiu a0, a2, 0x0168      ; x = 360 (720/2) + horizontal offset
>    addu  a1, y, a3           ; y = base + vertical offset
>    ```
>
>    `0x0168` = 360 = 720/2 is the horizontal centre of the OSD. A half-width
>    term added to 360 can only be a horizontal coordinate, and the matching
>    half-height term lands in `a1`. Because the half-*width* is added, `a0` is
>    the **left** edge, i.e. text is laid out left-to-right from `a0`.
>
> A worked example is `0x805B9520`: `s3 = t7 + (t3 - 0x185)/2` is a vertical
> centring offset inside a 389-pixel-tall band; that same `s3` is passed as `a1`
> to `0x8062FB80` (as `rect(27, s3, 760, 389)`) and then as the `y` of the text
> call at `0x805B955C`, while the constant `0x34` (52) is the `x`.
>
> `y` counts from the top: `0x8054E0CC` clears `rect(0, 0, 720, 120)` and then
> `rect(0, 120, 720, 480)`, i.e. two stacked horizontal bands, and the menu
> title at `y = 65..80` sits inside the first one. No call site builds a
> coordinate as `576 - y`, so there is no bottom-up flip to compensate for.
>
> Consequence for the payload: the existing `a0 = 50, a1 = 100` is already in
> the right order and in bounds; a string at `x = 50` is left-aligned 50 px
> from the left edge, 100 px down.
>
> `s926_screen.s` / `.bin` (216 bytes) trampolines that API: the hook word at
> `0x8064F0A8` becomes `j 0x80964240` (mid-image cave, 0x5F0 zero bytes), the
> payload saves `a0`-`a3`/`ra`, forwards the caller's three stack arguments,
> draws `"Hello World"` at `x=50, y=100`, then replays the four overwritten
> prologue instructions and jumps to `0x8064F0B8`.
>
> A one-word guard in the cave stops the nested call from recursing, and a
> counter lets the line draw on every 8th text call, after the first 64 (the UI
> must be initialized before the OSD globals are usable).
>
> ```
> llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_screen.s -o screen.o
> llvm-objcopy -O binary --only-section=.text screen.o s926_screen.bin
> python3 s926fw.py --zip2006 zip2006.exe hook \
>     AZ_S926_V2.35_UP_20-01-2024.bin app.bin s926_screen.bin out.bin \
>     --at 0x8064F0A8 --cave 0x80964240
> ```
>
> Verified: hook word decodes to a jump at `0x80964240`, payload matches the
> assembled bytes, `jal 0x8064F0A8` / `j 0x8064F0B8` / both PC-relative
> `bal ... addiu` pointer computations resolve to the guard and the string, and
> the AudioDSP section, the `0xB0` blob and the trailing 1 MB (resource
> container + DBs) are byte-identical to stock. **Not yet run on hardware**, so
> whether `(50,100)` lands where intended and how the OSD behaves under
> repeated draws is unproven.
>
> ---

# Original report (kept for the record)

Target: `AZ_S926_V2.35_UP_20-01-2024.bin` (4,988,984 bytes,
SHA-256 `087d11e1653b7c565fdd4bc242f40600667930db7265bf8fe210ae55b8d54840`),
compared against a full 8 MB SPI dump of V2.10 (`eprom_S926_V2.10.mpj`,
W25Q64FV).

## Short answer

**Yes, it is technically possible — but there is no off-the-shelf way.**
The *application* image is encrypted with the vendor's private tool/key, so you
cannot edit the update `.bin` and flash it back. The *boot code* at the start of
the SPI flash, on the other hand, is plaintext MIPS code that the CPU executes
from reset. That is the realistic entry point for custom code, and it is also
where the vendor decrypts the application, which means decryption can be hooked
without ever extracting the key.

Two things are directly modifiable today with no crypto work at all: the
satellite/channel databases and the OSD/UI resources (fonts, logos) — both are
plaintext / zlib-compressed.

---

## 1. Verified facts

### CPU / firmware family
* The first 64 KB of flash contains coherent **MIPS32 little-endian** code:
  44 × `jr ra` (`08 00 e0 03`), 69 × stack prologues
  (`addiu sp,sp,-imm` / `sw ra,...`), `ehb` and `mtc0 ... ,sel` (MIPS32r2),
  and 181/197 conditional branches resolve inside the 64 KB page
  (random data would give ~0).
* Boot banner string: `Boot V2.7`, plus `Load Code Start`, `Load Code Done`,
  `Boot start`, `Empty Upgrade`, `CPUfreq %d DRAMSize %d`,
  `----------Length Index -> %04d, Buffer Addr -> %lX-------------------`.
* Boot storage drivers named in strings: `SPI`, `NAND`, `UART`.
* `W25Q64FV @WSON8` string → 8 MB SPI NOR, SOP8/WSON8, readable with a CH341A.
* SoC is *not* conclusively identified. Load address `0x802B0000` (KSEG0) and
  the `0xBD12xxxx` peripheral window are MIPS-typical; the exact vendor
  (ALi / NationalChip / Montage class DVB-S SoC) is still an open question.

### Flash layout (from the V2.10 dump, same container as V2.35)

| Offset | Size | Content |
|---|---|---|
| `0x000000`–`0x002D6F` | 11.6 KB | **Plaintext** vendor stage-1 boot code (`Boot V2.7`, DDR/PLL/PHY init prints, UART/SPI/NAND load logic, relocation/pointer table) |
| `0x002D70`–`0x009BAF` | 28 KB | Obfuscated/encrypted vendor sections, tagged `XDrz4MAU`, `XDrz4PLL` (entropy ≈ 7.58) |
| `0x009BB0`–`0x00FFFF` | 25.7 KB | **Erased (0xFF)** — free space inside the boot sector |
| `0x010000`–… | header | Application container header, plaintext: magic `0x31415926` (π in BCD), `APP1NT78`, `GzRo100a`, `AudioDSP`, size `0x3A0584`, load `0x802B0000`, entry `0x802B01BC` |
| `0x010068`–`0x039B4A7` | 3.72 MB | Application payload — high entropy, **encrypted** |
| `0x039B4A8`–`0x03CFFFF` | 214 KB | Erased |
| `0x03D0000`–`0x045B19A` | 571 KB | Resource container: plaintext header + **zlib-compressed OSD/font/bitmap data** (one stream decompressed successfully to 18,400 B of BGRA pixels) |
| `0x0470000`–`0x049F99E` | 195 KB | **Plaintext** satellite/transponder database (`Amazonas`, `Star One C2`, …) |
| `0x04C0000`–`0x04CF67C` | 63 KB | Second plaintext database copy |
| `0x0710000`–`0x0776D38` | 421 KB | **Plaintext** default channel database |
| remainder | ~0.5 MB | Erased |

The last 4 MB of the flash is essentially unused — the update image occupies
less than half the chip.

### Crypto / integrity posture
* Header (first `0xA0` bytes) is plaintext in both versions; everything after it
  is high-entropy (≈ 7.997) and binwalk finds no signatures.
* No repeating-XOR key (tested periods 1–4096).
* No ECB block reuse: zero duplicate 16-byte blocks in 3.8 MB of payload.
* Two-time-pad test between V2.10 and V2.35 payloads: only 0.40 % equal bytes
  (random baseline 0.39 %) → payload is genuinely encrypted, not XOR-masked.
* The update `.bin` payload is byte-identical to the flash-resident container at
  a fixed offset (`flash = bin + 0xFFC8`), i.e. the same ciphertext is reused
  across versions and across the update/flash route.
* **No signature or checksum strings anywhere in the boot region** (searched
  `crc`, `sum`, `sign`, `auth`, `verif`, `check`, `magic`, `key`, `aes`,
  `decrypt`, `invalid`, `fail`, `error`): the only boot diagnostics are
  `Empty Upgrade`, `Load Code Start/Done`, `Boot start`.
* The container header has no visible hash/MAC field — just magic, sizes, load
  address, entry point and section names.

→ Integrity checking of the application image is **not observed**. That is an
inference (a signature could still hide inside the obfuscated `XDrz4` sections),
but the evidence points to "encryption used as copy protection", not secure boot.

---

## 2. Realistic routes to running custom code

### A. Modify what is already plaintext (no crypto, low risk)
* Satellite/transponder lists (`0x470000`, `0x4C0000`) and the default channel
  database (`0x710000`) are readable text — they can be edited and written back.
* The UI resource container at `0x3D0000` uses plain zlib streams with a small
  plaintext index, so logos, fonts and OSD graphics can be replaced and
  recompressed.
* Gives cosmetic/functional customisation, not new code.

### B. Patch the plaintext stage-1 bootloader (best path to real code execution)
The CPU starts at the SPI flash alias (`0xBFC00000` / `0x9FC00000`) and the code
there is plaintext MIPS. There are ~25 KB of erased flash **inside the same
64 KB boot sector** (`0x9BB0`–`0xFFFF`), so you can:
1. place your own MIPS32 LE payload in the erased area,
2. patch one branch/jump in the stage-1 code to call it at reset,
3. from there either blink/print over UART (proof of execution), or
4. hook the vendor routine that decrypts the application and either **dump the
   decrypted app over UART** or **patch it in RAM before it is started**. No key
   extraction required.

Requires: a CH341A (or similar) programmer + SOP8 clip, and static RE of the
11.6 KB plaintext loader (locate UART base/baud, the jump-to-app path, and the
decrypt call).

### C. Use the bootloader's serial download ("Empty Upgrade") path
The strings `Empty Upgrade`, `UART`, `Load Code Start/Done` and
`Length Index -> %04d, Buffer Addr -> %lX` describe a serial loader that takes
length/data pairs and copies them to RAM buffer addresses. If it does not
authenticate the payload, an RS232 session can push arbitrary MIPS code into RAM
and jump to it — no hardware modification at all. The protocol has to be
reconstructed from the plaintext loader code first.

### D. Not viable: re-signing the .bin
The app encryption key/tool is not public, the cipher survives all simple
attacks, and no key material is exposed in the plaintext boot area. Custom
*application* builds are therefore only reachable through B (runtime patch) or C.

---

## 3. Risks

* **Bricking** — recoverable: the full 8 MB image is archived and the flash is a
  standard W25Q64FV; a CH341A restores it. Keep the dump before writing anything.
* The first 64 KB may be write-protected by status-register bits at runtime —
  irrelevant with an external programmer.
* Hidden integrity checks inside the obfuscated sections cannot be ruled out
  until the loader is reversed.

---

## 4. Suggested order of work

1. Read the current flash with a CH341A, verify against the archived dump
   (confirms the toolchain and gives a restore image).
2. Find UART TX/RX pads, capture the boot log (confirms baud + gives feedback).
3. Static RE of the 11.6 KB plaintext loader: UART base, entry path, decrypt
   routine, serial-download protocol.
4. Minimal payload in `0x9BB0` (UART "hello"), patched in from reset → proves
   arbitrary code execution.
5. Dumper payload: capture the decrypted application from RAM → full firmware
   image in plaintext → normal RE/patching from then on.

---

## 9. GPIO / pad analysis (V2.35 app image, after the string patch was confirmed on hardware)

The `Hello World` string patch is confirmed working on the flashed unit, so the
decompressed app image (`work/v235_app.bin`, base `0x802B0000`) is exactly the
code that runs.  The following was extracted from it and from the stage-1
loader (`work/stage1.bin`, base `0x80000010`).

### 9.1 The GPIO controller

Register block **`0xBD0B0000`** (KSEG1, uncached).  Banks are 0x38 bytes apart:

| bank | dir (out-enable) | input level | output latch |
|------|------------------|-------------|--------------|
| 0 | `0xBD0B0000` | `0xBD0B0004` | `0xBD0B0008` |
| 1 | `0xBD0B0038` | `0xBD0B003C` | `0xBD0B0040` |
| 2 | `0xBD0B0070` | `0xBD0B0074` | `0xBD0B0078` |
| n | `0xBD0B0000+0x38*n` | `+0x04` | `+0x08` |

Extra per-bank/global registers seen in the driver: `0x84` (10-bit field),
`0x88` (IRQ status/ack: bits 0..4 pending, bit 6 ack, bit 7 enable),
`0x8C` (IRQ config, 4-bit), `0x48`/`0x4C` (5-bit / 2-bit mode fields).
I2C pins and the tuner bus are *not* in this block.

Evidence (all in `work/app.dis`):

```
80402270  out(bank0) |= mask          ; set bits
80402290  out(bank0) &= ~mask         ; clear bits
804022b8  *arg = out(bank0)           ; read back
804022f0  *arg = in(bank0)            ; read pin levels
80402308  dir(bank0) = arg            ; 0 = input, 1 = output
80403768  out(bank1) |= mask
80403788  out(bank1) &= ~mask
804037b0  out(bank2) |= mask
804037d0  out(bank2) &= ~mask
804038b0 / 804038e8 / 80403900        ; IRQ enable / pending / config (0x88, 0x8C)
```

Driver: entry `0x803F7010`, task `0x803F7B20`, name string `DRV_GPIO_Task`
(`0x8090EFF8`), semaphore `GPIOSEM` (`0x8090EFD4`), 20 line descriptors of
16 bytes at `0x80ACC958`.  IRQ handler task `0x80402BC8`.

### 9.2 Pin numbering

The SDK uses one flat pin number, `pin = bank*32 + bit`, and the banks are the
Novatek pad groups in the order **C, P, S, L, D, H, A, DSI** (group bases
`0x00, 0x20, 0x40, 0x60, 0x80, 0xA0, 0xC0, 0xE0`).  The firmware itself logs

```
"EN_DRV_GPIO_PORT_H 0x%x"   ; string 0x8090EFDC, printed from 0x803F71E4
```

i.e. the board / panel code works on **port H = pins `0xA0..0xBF` (160..191)**.

### 9.3 The tuner is *not* on GPIO

The tuner/demod is driven over a dedicated 2-wire serial ("2WS") path
(`"DEMOD DRV_2WS_Open Fail"` `0x80972778`, code `0x8066E10C`), plus the SDK
I2C0/I2C1 drivers (`0x80677F2C`, `0x806781E4`).  Both stage-1 and the app also
use an unidentified serial/mailbox block at **`0xBD080000`**
(`+0x0C`/`+0x1C` timing = `0x6B3B0300`/`0x6B3B0B00`, `+0x14` TX, `+0x18` bit
`0x100` = busy/done, `+0x04` RX, `+0x10` 3-bit clock divider; identical code at
`0x800013A0..` in stage-1 and `0x803F43xx..` in the app).  On these Novatek STB
designs the tuner pads (2WS clock/data, AGC, RF switch, and usually the LNB
controller EN/VSEL/22 kHz lines, which sit behind the demod's own GPIO
expander) are dedicated function pads selected outside the GPIO block above.
They cannot be turned into GPIO by writing `0xBD0B0000` alone.

### 9.4 The smart-card reader

The driver pool (`0x8090C4A0`..`0x8090C5C0`) lists
`MAIN, DrvPool, UART0, SYSTEM, EVENT, FLASH0, I2C0, STBC_MISC, STBC_GPIO, RTC0,
PBC0, IR0, I2C1, ADC, TSPU, STC, VDEC0, ADEC0, VIDLAYER0/1, OSD1/2, CURSOR1/2,
JPU0, VMIX0, TVE0, VTG0, HDMI001` — **there is no ISO-7816 / smart-card
controller registered**.  Card handling is application-level (CA strings
`NagraVision S.A.`, `Viaccess`, `Irdeto`, `Conax`, `"Card Inserted"`,
`"Smartcard out"`, `"CardNoVer"`), so the slot is served either by
`STBC_MISC`/`PBC0` or directly by a few SoC pads.

Their exact pin numbers are *not* recoverable from the images by pure static
analysis: the CA code reaches the GPIO layer through the driver handle and a
function-pointer table, and the card messages are looked up through the string
ID table (no `lui`/`addiu` reference to any of them exists).

### 9.5 What this means for pin reuse

* Free GPIO use is possible on the `0xBD0B0000` banks, but you must know which
  pad is bonded to what — the app image does not contain a readable pin/pad
  table, and `0xBD0B0000` writes only take effect on pads whose pinmux already
  selects GPIO mode.
* Tuner pads: dedicated function, not usable as GPIO without changing pinmux
  (and it would kill tuning).
* Card slot: 3-4 signal pads plus card-detect; giving up the reader frees them,
  but they are ISO-7816 pads (3.3/5 V, series resistors, pull-ups), and whether
  the SoC route is a hardware ISO-7816 block or bit-banged GPIO is still open.
* To settle 9.4/9.5 the next concrete step is runtime, not static: hook a
  function that is *known* to run (the OSD text renderer used by the patched
  strings) and dump/scan the GPIO banks from the payload.

### 9.6 Runtime GPIO probe (built, not yet flashed)

`AZ_S926_V2.35_gpiomon.bin` / `W25Q64FV_az_america_s926_GPIOMON.bin` reuse the
working OSD-text hook at `0x8064F0A8` (cave `0x80964240`, 472-byte payload
`s926_gpiomon.s`).  Once the UI is up, every 4th text draw updates one GPIO
bank and advances to the next, so all eight banks cycle about every 32 draws:

```
0 xxxxxxxx      bank 0 input register, x=10 y=80
1 xxxxxxxx      bank 1, y=104
...
7 xxxxxxxx      bank 7, y=248
```

The payload only reads `0xBD0B0004 + 0x38*n`, so no pad is driven and no
direction/output register is written.  It reads the banks itself instead of
calling the SDK's pin API, so it works without a driver handle.  The UI string
table is left stock: anything that appears on screen comes from this payload.

Firmware check: `parity` = `0xef756984` OK, decompressed app differs from stock
only at the hook word and the cave, and the payload was exercised in Unicorn
(one bank per call, correct lowercase hex, `$sp` balanced, bank index wraps
7 -> 0).

**First hardware result (2026-11-26): nothing on screen at boot.** That is
expected, not a sign that the pins have to be driven: all 21 call sites of the
hooked API live in the menu/banner renderer (`0x8052xxxx`-`0x8055xxxx`, reached
through the display task `0x8051B268` that the boot path starts at
`0x803D3A54`), so the payload only runs while the receiver is drawing its own
UI text - the plain TV picture draws none. The `64`-call warm-up in
`s926_gpiomon.s` also delays the first paint. `s926_gpiomon2.s` (460 bytes) is
the same probe without the warm-up (draws from the 8th text call, one bank per
call, all eight lines filled within eight draws) and ships as
`AZ_S926_V2.35_gpiomon2.bin` / `W25Q64FV_az_america_s926_GPIOMON2.bin` (SHA-256
`c26e5d527fe7d69151a6b8cf903f55c85014cf3fdc96ddb99691d3ef03b26825`, parity
`0xb9214eee` OK, served app differs from stock only at the hook word and the
cave).

Static confidence for eight banks: the pin dispatcher at `0x80402318` rejects
`a0 >= 8` and indexes an 8-entry jump table at `0x808D137C`, and pins are
`bank*32 + bit` over the C,P,S,L,D,H,A,DSI pad groups.

Procedure with the card reader: with the monitor on screen, apply 0 V (and
separately 3.3 V through ~1 kOhm) to one card contact at a time - C2 RST,
C3 CLK, C7 I/O, and a card-detect switch - and note which hex digit/bit
changes.  Do not drive C1 VCC or C5 GND.  The contact that moves a bit is the
pad for that line; the bank is the leading digit, the bit is the hex digit
position in its word (bit 0 = rightmost).  The output/drive test is then built
for that bank only, instead of walking all 256 pads blind.

### 9.7 First hardware reading (2026-11-26, unit flashed with GPIOMON2)

The table does render, but only on the pages that call the hooked text API:
`Installation > Antenna Setting`, `USALS Setup`, `Patch Menu`, `Priority List`.
Plain TV and the other menus draw no text through `0x8064F0A8`, so the overlay
is invisible there.  That matches the 21-call-site analysis in 9.6 and is the
final confirmation that the hook works.

One snapshot supplied by the operator (`pin_changes.txt`), card-detect switch
connected and held:

```
C  (bank 0)  7E0400FF   bits 0-7, 10, 25-30
P  (bank 1)  00000000   none
S  (bank 2)  00000000   none
L  (bank 3)  07B807B8   bits 3,4,5,7,8,9,10,19,20,21,23,24,25,26
D  (bank 4)  2460BB14   bits 2,4,8,9,11,12,13,15,21,22,26,29
H  (bank 5)  00000015   bits 0,2,4  (flat pins 160,162,164)
A  (bank 6)  000000F3   bits 0,1,4,5,6,7
```

Bank 7 (DSI) is missing from the capture; its line is the last one painted
(`y = 248`) and may be clipped at the bottom of the OSD area or erased by the
menu repaint.  `P` and `S` read all-zero (nothing bonded / nothing driving).

Two things this snapshot cannot do by itself: it is one state only, so the
switch bit cannot be isolated (a card-detect contact must move exactly one
bit; the other banks must stay put).  A second capture with the switch in the
opposite position, or just the name of the digit that flips, settles it.

C2/C3/C7 showed no activity on a meter.  Expected: the CA stack keeps the
ISO-7816 interface idle (no clock, RST low, I/O released) until it actually
runs a card session - i.e. on a scrambled channel or in a CA/smart-card page -
and a 3.3-5 MHz clock reads as a near-constant DC level on a multimeter
anyway.  If the reader is bit-banged from this GPIO block, one digit in one
bank will look unstable while a card session runs; if every digit is rock
steady, the ISO pads are dedicated function pads outside `0xBD0B0000` (same
conclusion as the tuner in 9.3) and only card-detect is ours to use.

Switch found on the GPIO block => the drive test is built for that single bank
and bit, never for a blind sweep.

### 9.8 Full 8-bank capture and the direction probe (GPIOMON3)

Complete snapshot from the operator (card-detect switch connected):

```
C   (0)  7E0400FF      L (3)  07B807B8      H (5)  00000015      DSI (7) 00000000
P   (1)  00000000      D (4)  2460BB14      A (6)  000000F3
S   (2)  00000000
```

`P`, `S` and `DSI` read all-zero (nothing bonded / nothing driving).  Live pad
groups are `C`, `L`, `D`, `H` and `A`.

Operator observations: zapping channels moves several bits *at the same time*
in more than one bank (tuner/demod/panel traffic - those pads are in use), while
the card switch moves bits one at a time.

An input word alone cannot answer "can I drive this pad": it does not say
whether the pad is an output, and writes only land on pads whose pinmux already
selects GPIO.  The out-enable register at `+0x00` (write site `0x80402308`,
read site `0x804022f0` reads `+0x04`) does answer the first half.  `GPIOMON3`
is `s926_gpiomon2.s` extended to print both words per bank:

```
0 iiiiiiii dddddddd     i = input level, d = out-enable (1 = firmware drives it)
...
7 iiiiiiii dddddddd
```

Build: `s926_gpiomon3.s` (600 B) -> `s926_gpiomon3.bin` ->
`AZ_S926_V2.35_gpiomon3.bin` (parity `0xb53ea25b` OK) ->
`W25Q64FV_az_america_s926_GPIOMON3.bin` (SHA-256
`970f4ffd835f5c52da48deba7e7dc29ce4b399f1caa39cbbb68387f8aeb992fe`).  Verified:
served app differs from stock in 91 runs / 297 bytes, first `0x8064f0a8` (= hook
word `0x08259090`, `j 0x80964240`), last `0x809643e7`, payload byte-exact at the
cave, rest of the cave untouched.

Reading: a `d` bit of 1 means the firmware already owns that pad (do not
steal it).  `d` = 0 plus a bit that never moves means an idle input and the
best reuse candidate; the final proof is still write + meter.

### 9.9 Direction words: what the firmware owns (2026-11-26)

> **SUPERSEDED - see 9.12.**  The two words printed by `GPIOMON3` are *not* an
> input word and an out-enable word; they are the panel controller's last
> command word and its status word.  Everything derived below from them, and
> the `e & ~d` interpretation in 9.11, is void.


Second capture, now `n iiiiiiii dddddddd` (`i` = input level, `d` = out-enable):

```
0 7E0400FF 7E40AA00      4 2460BB00 000000A1
1 00000000 000004C6      5 00000015 00000080
2 00000000 00000000      6 000000F3 00000001
3 07B807B8 00000000      7 00000000 00000000
```

`d` = 1 means the firmware has that pad's output driver enabled, i.e. the pad
belongs to the firmware.  Only **21 pads** are driven in the whole 256-pad
space:

| bank | group | driven bits (`d`) | not driven | of those, input reads 0 |
|------|-------|-------------------|-----------|--------------------------|
| 0 | C   | 9,11,13,15,22,25,26,27,28,29,30 | 21 | 12: 8,10,12,14,16,17,19,20,21,23,24,31 |
| 1 | P   | 1,2,6,7,10                      | 27 | 27 |
| 2 | S   | -                               | 32 | 32 |
| 3 | L   | -                               | 32 | 18: 0,1,2,6,11,12,13,14,15,16,17,18,22,27,28,29,30,31 |
| 4 | D   | 0,5,7                           | 29 | 19 |
| 5 | H   | 7                               | 31 | 28 |
| 6 | A   | 0                               | 31 | 26 |
| 7 | DSI | -                               | 32 | 32 |

The other column is just as informative: pads that are *not* driven but read 1
(`C` bits 0-7 and 18, `L` bits 3,4,5,7,8,9,10,19,20,21,23,24,25,26, `D` bits
8,9,11,12,13,15,21,22,26,29, `H` 0,2,4, `A` 1,4,5,6,7) are held high by
something on the board - a key matrix, a detect contact, an interrupt line, a
chip's output.  They are in use even though the SoC is not driving them, so
they are the worst candidates.  The best candidates are the 194 pads that are
neither driven nor pulled high.

`d` alone still does not prove a pad is usable: the out-enable bit only has an
effect if that pad's pinmux selects GPIO.  That is what section 9.11 measures.

### 9.10 "Disable the smartcard and the tuner to get all pins" - what that can and cannot buy

It cannot buy the tuner pins.  The tuner/demod sits on the 2WS bus (`0xBD080000`)
and the SDK I2C controllers, and those pads are dedicated function pads muxed
outside `0xBD0B0000` (9.3).  "Disabling" the tuner in firmware stops the
traffic; it does not hand the pad back, because pad ownership is set by the
pinmux, not by which driver is running.  The same is true of the smart-card
pads: the driver pool has no ISO-7816 controller (9.4), so the reader is either
bit-banged through this GPIO block or wired to fixed-function pads, and in both
cases stopping the CA stack only ends the traffic.

Even if the pinmux were flipped, those nets are still routed to the tuner chip
and the card connector.  An output would drive the tuner's input pin (usually
harmless, but the tuner keeps loading the net), and you still cannot route the
pad to a new connector - the pad is under the SoC, not on a free header.

What "disabling" does buy is real, just smaller: every pad the firmware stops
touching becomes a pad you can drive without a fight, and the CA/tuner tasks
stop polling pins (which removes spurious reads of your new inputs).  That is
worth doing *after* the usable set is known, not instead of measuring it.

So the practical goal is not "all 256 pads": it is the subset that is (a) in
GPIO mode, (b) not driven by the firmware, (c) not held by another chip.  (c)
came out of 9.9, (b) too; (a) is measured next.

### 9.11 GPIOTEST - does the pad follow the latch?

> **SUPERSEDED - see 9.12.**  The hardware run returned `e = 00000000` for all
> eight banks, which 9.12 explains: there is no 32-pad latch behind
> `0xBD0B0000 + 0x38*n` to follow.


Payload `s926_gpiotest.s`, same hook `0x8064F0A8`, same cave `0x80964240`.  One
bank per OSD text call:

```
0 eeeeeeee dddddddd      e = pads that followed the latch (GPIO mode, free)
...                      d = out-enable word (firmware-driven pads)
7 eeeeeeee dddddddd
```

Per pad with `d` bit = 0:

```
dir |= mask;  latch |= mask;  read in  -> hi
              latch &= ~mask; read in  -> lo
dir &= ~mask; latch = original
echo bit = (hi == 1) && (lo == 0)
```

i.e. the pad is driven for a few hundred nanoseconds, both levels are read back,
and the original `dir`/`latch` values are written back.  A `1` in `e` means the
pad really is a GPIO output and nothing is fighting it.  A `0` means either the
pinmux selects another function (the usual case for tuner/CA/video pads) or
something on the board holds the net - both mean "do not use".

Contention is momentary by construction, so this is not the blind sweep that
was ruled out; nothing stays driven after the call.

Build: `s926_gpiotest.bin` 756 B -> `AZ_S926_V2.35_gpiotest.bin` (parity
`0x6316b930` OK) -> `W25Q64FV_az_america_s926_GPIOTEST.bin` (8,388,608 B,
SHA-256 `df6e39f5ec4b87fa22a531f706480c262ebc25f67707f75952c2ddc2cf6370f1`).
Verified: 115 runs / 392 bytes vs stock, first `0x8064f0a8` (`d8ffbd27` ->
`90902508`), last `0x80964483`, payload byte-exact at the cave.

Reading the result: the `e` word is the usable-pad map of that bank.  Compare it
with the `d` word; `e & ~d` is the set of pads that are GPIO-mode and free.
Then, to make sure a pad is not the card reader, open a CA page or insert a card
and check that its `d` bit does not appear - if the CA stack bit-bangs the
reader, the reader pads switch to output only during a card session.

### 9.12 Correction: `0xBD0B0000` is the panel controller, not a 256-pad GPIO array

Third capture (`pin_changes_3.txt`, `n eeeeeeee dddddddd`):

```
0 00000000 7E40AA00      4 00000000 000000A1
1 00000000 000004C6      5 00000000 00000080
2 00000000 00000000      6 00000000 00000001
3 00000000 00000000      7 00000000 00000000
```

The `d` column is byte-for-byte the `d` column of 9.9 and the `e` column is
uniformly zero.  That is not "no pad follows the latch": it is the same two
registers read again, and the momentary drive never reached anything because
`+0x00`/`+0x04`/`+0x08` are not direction/level/latch registers.

**Proof that `+0x00` holds a command word.**  `0x80401248` takes one flag,
builds the literal `0x7E40AA00` (flag set) or `0x7E405500` (flag clear) and
calls `0x80401228` -> `0x80402308`, which is `sw $4, 0($0xBD0B0000)`.  The
`d` word captured on every run, `0x7E40AA00`, is that literal read back - the
register returns what was last written to it.

**Proof that `+0x04` is a protocol response, not pad levels.**  The app reads
it (`0x804022f0`) into a stack slot and feeds the word to `0x80401280`, a
decoder that dispatches on the top byte (`0x7E`) and then on the second byte
(`0x02`, `0x04`, `0x09`, `0x0F`, `0x40`, `0xF0`, `0xF1`, ...), with a 41-entry
handler table at `0x808D12D8`.  `0x80401418` builds the outbound word the same
way: `0x7E000000 | (reg << 16) | (arg << 8) | arg`.  The captured input word,
`0x7E0400FF`, carries the same `0x7E` prefix.  So the block is a
command/response interface, and `0x7E` is its opcode class.

**What the block actually is.**  A front-panel (display + key + lamp) controller:

| offset | meaning | evidence |
|--------|---------|----------|
| `0x00` | command word (`0x7E....`) | `0x80402308` write site; `0x80401248` literal |
| `0x04` | status/response word | `0x804022f0` read, decoded at `0x80401280` |
| `0x08` | control flags, bit 0 and bit 8 | `0x80402270`/`0x80402290`, `0x804022d0` |
| `0x10` | display on / brightness, `value << 7` | `0x8041F0B0` |
| `0x14` | display timing (`0x0783xxxx`, `0x2387`) | `0x8041F050` |
| `0x18`,`0x1C` | display enable bits | `0x8041F0F0`, `0x8041F130` |
| `0x90`,`0x94`,`0x98` | 7-segment nibble ports (4 digits x 3 bits) | `0x8041EE70` |
| `0x9C` | 12-bit lamp/relay latch, `n < 12`, RMW set/clear | `0x8041ECF0` |
| `0xA0` | 12-bit key/input word, bit test, `AND 0xFFF` | `0x8041EE18` |
| `0xA4` | 12 packed level/PWM fields (shift/width from table `0x80A0BAA0`, 3 bytes per channel) | `0x8041ED38` |
| `0xA8` | flag register, set/clear by mask | `0x8041EC80`, `0x8041ECA0` |
| `0xAC` | plain word register, read/write | `0x8041ECC0`, `0x8041ECD8` |

Stage-1 has the same 12-bit helpers at `0x8000A3E8` (write `0xBD0B009C`) and
`0x8000A430` (write `0xBD0B00A0`), both with `sltiu $2,$4,0xc` - twelve
channels, exactly.

The SDK "GPIO" driver on this die is a thin pin-owner layer in front of this
block: `0x803F7010` initialises 20 line descriptors of 16 bytes at
`0x80ACC958`, task `0x803F7B20` walks them, and the actual set/get ends in the
12-bit helpers above (`0x8041ECF0`, `0x8041EE18`), with the pin index checked
against `0x29`.  There is no 32-bit-per-group direction/latch array here.

**Consequences.**

* There is no 256-pad array and therefore no "194 free pads"; 9.9 and 9.11 are
  void.  `GPIOTEST`'s all-zero echo is the correct result and it confirms this
  model rather than contradicting it.
* The real reusable resource on this block is the **12 lamp bits at `0x9C`**
  (plus the 12 level fields at `0xA4`).  A S926 front panel is a 4-digit
  7-segment display plus a few keys, so most of the twelve are very likely
  unconnected or spare - and the three unused pins on the display connector,
  two of which reach the SoC through a resistor pack, are exactly the sort of
  net a spare lamp/key line would be on.
* Those pins are output-only lamp sinks/sources driven by the panel block, not
  general-purpose bidirectional pads; the pinmux for them is not exposed by any
  register the firmware touches.

### 9.13 PANELTEST - dump the block and sweep the twelve lamp bits

`s926_paneltest.s` -> `s926_paneltest.bin` (743 B), same hook
(`0x8064F0A8`) and cave (`0x80964240`).  Every OSD text call paints, most
important line first (the bottom of the OSD area can be clipped, 9.8):

```
LAMP ALL ON      or LAMP ALL OFF
9C XXXXXXXX      <- also written by the payload
A0 XXXXXXXX
90 XXXXXXXX
94 XXXXXXXX
98 XXXXXXXX
A4 XXXXXXXX
A8 XXXXXXXX
```

and forces `0xBD0B009C` to `0xFFF` for 2048 text calls, then to `0x000` for
the next 2048, so a multimeter on a spare connector pin sees a long static
window in each state while the last line says which state is active.  A pin
that follows that line is one of the twelve lamp outputs.

Build and verify:

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_paneltest.s -o s926_paneltest.o
llvm-objcopy -O binary --only-section=.text s926_paneltest.o s926_paneltest.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_paneltest.bin AZ_S926_V2.35_paneltest.bin \
    --at 0x8064F0A8 --cave 0x80964240
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_paneltest.bin \
    W25Q64FV_az_america_s926_PANELTEST.bin
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_paneltest.bin` | 4,988,984 | `3c89976aa6ebd9b169cc45d6be34704789ec80d385ad09b3b974ff59124a81e0` |
| `W25Q64FV_az_america_s926_PANELTEST.bin` | 8,388,608 | `ca881230d1c173d1978b7b238a380c7d3b5ab8af7165e141e42d739f9fb65b55` |

Container parity `0xc5f1bacf`.  Verified by unpacking the built container and
diffing against `work/v235_app.bin`: 398 bytes differ, first `0x8064F0A8`
(`d8ffbd27` -> `90902508`, `j 0x80964240`), last `0x80964525`, the 743 payload
bytes are byte-exact at the cave and the rest of the cave is untouched.

Size limit: the app container is spliced into a fixed region, so the
recompressed stream must not exceed the stock 3,267,424 bytes (`hook` errors
with `app container grew to ..., which overruns the next region`).  763 bytes
of payload overflowed by 4 bytes; 743 fits (3,267,380).

How to read it: note the value of `9C` and the last line, put the meter on each
of the three spare connector pins against ground, and record the level in both
states.  A pin that is high in `LAMP ALL ON` and low in `LAMP ALL OFF` is lamp
bit *n*; `9C` tells you which bits the firmware itself keeps set (those are in
use), and a bit that never appears in `9C` on any menu page is free.

### 9.14 I2CKEY - send key events out on the tuner bus

Goal: with an Arduino on the demod's SDA/SCL, learn which remote/panel button
was pressed without decoding the IR receiver at all.

**Panel event queue.** `0x80401280` decodes the panel controller's `0x7E..`
words and pushes two classes into a 16-entry ring with `0x80400AA0(word)`:

| reg byte | action |
|----------|--------|
| `0x02` | `0x804013C4` pushes the whole word, clears a flag at `0x80A09D89` |
| `0x04` | `0x8040136C` pushes the whole word |

`0x80400AA0` is a 15-instruction leaf function - no calls, no stack - and it
has exactly two callers, both in that decoder.  That makes it the cheapest
single hook point for every panel/remote event:

```
0x80400AA0  lui   $7, 0x80ac
0x80400AA4  addiu $5, $7, 0x281c      ring base 0x80AC281C
0x80400AA8  lw    $8, 0x281c($7)      head
0x80400AAC  lw    $6, 0x4($5)         tail
```

The ring lives at `0x80AC281C` (head), `0x80AC2820` (tail), entries
`0x80AC2824 + 4*i`.

**Bus.** `0xBD080000` is the SoC's 2-wire master: `+0x14` is the byte to
shift, `+0x18` is control/status.  From `0x803F43B0` (the vendor one-byte
write) the control word is `0x700 | flags` with bit 3 = START and bit 0 =
STOP, and the status bit `0x00100000` reads back set when the byte is done:

```
+0x18 = 0x708   +0x14 = address<<1     poll 0x100000     (START, no STOP)
+0x18 = 0x709   +0x14 = data byte      poll 0x100000     (STOP)
```

`0x803F4338(byte, flags, mask, retries)` is that primitive;
`0x803F4658(mask, value, retries, mode)` is the response wait.  The driver
struct seen by both is at `0x80ABC100` (not `0x80ACC110` as 9.12 guessed), with
the address byte at `+0x0B` and the data byte at `+0x0E`.

**Payload.** `s926_i2ckey.s` (360 B) hooks `0x80400AA0`, filters
`(word >> 24) == 0x7E && ((word >> 16) & 0xFF) == 0x04`, and writes three
bytes to slave `0x42`:

```
0x84 (0x42 write)   key_byte1 = (word >> 8) & 0xFF   key_byte2 = word & 0xFF
```

Every wait is a bounded `0x8000`-iteration poll; on timeout the payload
restores registers and returns, so a dead bus cannot wedge the box the way
PANELTEST did.  It touches no panel register and no vendor driver, and the
two overwritten instructions are replayed before `j 0x80400AA8`.

Build and verify:

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_i2ckey.s -o s926_i2ckey.o
llvm-objcopy -O binary --only-section=.text s926_i2ckey.o s926_i2ckey.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_i2ckey.bin AZ_S926_V2.35_i2ckey.bin \
    --at 0x80400AA0 --cave 0x80964240
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_i2ckey.bin \
    W25Q64FV_az_america_s926_I2CKEY.bin
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_i2ckey.bin` | 4,988,984 | `3bb91a2199566aea3e7757b720fe70a99fa219bda7599a47413dcba22f270737` |
| `W25Q64FV_az_america_s926_I2CKEY.bin` | 8,388,608 | `1ae5ef84df7727a33ea67c9b3415d6934a5b6f08dd6be0d8ffc59c6d81da6a66` |

Container parity `0x05d086bd` (OK).  The recompressed stream actually shrank
(3,267,424 -> 3,266,948), so the old 44-byte headroom is gone as a limit for
this hook.  Verified by unpacking: 246 bytes differ from stock, first
`0x80400AA0` (`ac80073c` -> `90902508`, `j 0x80964240`), last `0x809643A3`;
the payload is byte-exact and the rest of the cave is untouched.

**Arduino side.** `arduino/s926_i2c_slave/s926_i2c_slave.ino` is a passive
slave at `0x42` that prints `key event: aa bb` for every write.  The S926
SoC is master-only, so the Arduino must never start a transfer, must not hold
SDA, and must not stretch SCL.

**How to read it.** Flash `W25Q64FV_az_america_s926_I2CKEY.bin`, wire the
Arduino to the demod's SDA/SCL plus ground, open the serial monitor, and press
each button.  Every press that goes through the panel controller prints one
line; the two bytes are the button's identity, so the map can be built once
and then moved into the sketch (or into an on-screen readout later).  If
nothing prints at all, the remote's IR is not going through the panel
controller (`STBC_IR_ISR` path) and the IR receiver itself has to be decoded.

**Risks.** The write is issued from whatever context calls the panel decoder,
so it can collide with a tuner transfer already in flight; the demod may then
return an error and tuning can drop out (accepted).  If the payload does not
run at all, the box behaves exactly as stock apart from the two replayed
instructions.  `W25Q64FV_az_america_s926.bin` remains the restore image.

### 9.15 FBPROBE - display engine scan and the app's own framebuffer

**Question.** The app draws its whole UI through its own graphics library, so
before any Doom-style port there has to be an answer to "where are the
pixels?".  `0xBE180000` is the display block the driver pokes (9.7), but the
registers that decide where the OSD plane is fetched from were never read.
`s926_fbprobe.s` reads them, and paints a pattern to prove the mapping.

**Hook.** `0x8064F0A8` again (cave `0x80964300`), four prologue instructions
replayed, exactly like `s926_screen.s`.  The dump runs on the **first** text
draw: all 21 call sites of that API live in the menu renderer
(`0x805281B0`..`0x80573428` plus three banners), so the first call is already
from a page whose surface and display engine exist.  An earlier build waited
96 calls, which is pointless once the caller set is known and only delayed the
report.  The payload then repaints every 8th call.

**Collected read-only.** 128 words, `0xBE180000`..`0xBE1801FC`, printed four
per line with the eCos `diag_printf` at `0x8075BC68` (`"%08x %08x %08x %08x"`),
which is the same console that produced the boot log.  No UART register is
written directly, so the output cannot collide with the app's own driver.

**What the surface is.** The rect API `0x8051F770(x, y, w, h, colour)` loads a
handle from `0x80A05034` and passes it to `0x46E4F8`.  `0x415D38` is not a
lookup at all - it is `jr $ra` / `lui $2,0x8000`, i.e. "return the KSEG0 tag" -
so the object is `0x80000000 | (handle & 0x0FFFFFFF)`.  Its layout, from
`0x8046D950` (solid fill) and `0x8046DAE8` (32bpp memcpy row fill):

| offset | meaning |
|---|---|
| `+0x08` | handle, checked against the id |
| `+0x10` | owner/device object |
| `+0x14` | lock id used by `0x46B8C8` / `0x46B908` |
| `+0x4C` | width (halfword), 720 |
| `+0x4E` | height (halfword), 576 |
| `+0x50` | pixel format index 0..13, dispatched through `0x808F11C0` by `0x8046D8C0` |
| `+0x5C` | palette / second buffer |
| `+0x60` | pixel buffer base - the row fill copies `colour` here |
| `+0x8C` | format class 1..3, where 1 is the 32bpp `sll x,2` path |

The probe prints `SF <handle> <object> <pixel base>` and then the first 32
object words, so pitch/format do not have to be guessed.  A candidate OSD base
register in the `R` dump that equals (KSEG0 or physical) that pixel base
confirms the hardware scans the same buffer the UI renders into.

**Paint.** Four rows of colour bars at row 64 of the pixel buffer (2880 words),
written directly - no call into the graphics library, so there is no chance of
re-entering its surface lock from inside the text renderer.  Row 0 was the
first choice but it is overscanned on this TV: the GPIO table drawn at
`y=80..248` was visible, a row-0 paint was not (§9.7).  Row 64 is placed with
`pitch = width(+0x4C) * 4`, i.e. the 32bpp assumption; if the surface turns out
to be 16bpp the bars land elsewhere inside the same buffer, which is harmless
for a probe.  Guarded to a 4-byte-aligned KSEG0 buffer and a physical handle;
otherwise the probe only prints.  Repainted every 8th text call so the UI's own
redraws do not hide it.  `PB <buffer>` is printed once (the printed address is
the buffer base, before the +row offset).

**Build.**

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe.s -o s926_fbprobe.o
llvm-objcopy -O binary --only-section=.text s926_fbprobe.o s926_fbprobe.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_fbprobe.bin AZ_S926_V2.35_fbprobe.bin \
    --at 0x8064F0A8 --cave 0x80964300
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_fbprobe.bin \
    W25Q64FV_az_america_s926_FBPROBE.bin
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_fbprobe.bin` | 4,988,984 | `fd877fc3766151b32a60c0d0cc54d2cf0546ace5bf3df56081de066f0619b0e3` |
| `W25Q64FV_az_america_s926_FBPROBE.bin` | 8,388,608 | `170e85f51a62f53a43d74f6f70c5b5f73cf4c26ab140d5069310e4ba22a7f86a` |

Container parity `0x1e23d065` (OK), stream 3,267,424 -> 3,267,024.  Verified by
unpacking: 198 words differ from stock, first `0x8064F0A8`, last `0x80964680`
(inside the 898-byte payload); the payload is byte-exact and the rest of the
cave down to `0x80964830` is still stock zeros.

**Compressor caveat (new).** The vendor compressor is not monotonic in the
payload size.  The same 878-byte payload produced a normal stream at cave
`0x80964300` and a stream ~129 KB larger - over the 0x3D0000 region limit -
at cave `0x80964240`; sizing tests around the boundary gave OK/FAIL/OK for
1140/1150/1160-byte truncations.  So a "container grew" error means try another
cave offset before shrinking the payload.

**How to read it.** Flash the SPI image, capture the console at 115200 8N1
(the same Bus Pirate UART bridge that produced `serial_out.sh`), and run
`fbprobe_decode.py <log>`.  The decoded `R` block gives the plane base and
stride/format candidates; `SF`/`S` give the software surface; `PB` says
whether the bars were painted.  **The probe only runs where the UI draws
text**, so open `Installation > Antenna Setting` (or USALS Setup, Patch Menu,
Priority List) and leave the capture open; the TV picture itself calls nothing
through `0x8064F0A8`.

**First hardware run (2026-11-28).** The image was flashed and booted, and the
capture (`serial_out_2.sh`) is byte-for-byte the stock boot log up to
`bOK:1 180 180 21 21` - no `FBPROBE`, no `SF`, no `PB`.  The decoder therefore
reported "no output at all".  That build waited 96 calls before printing and
painted at the overscanned row 0, so the report was revised to fire on the
first text draw and to paint at row 64.

**Second hardware run - the box froze.** With that revision flashed, the
receiver stopped on the standby clock screen (`22:00` at the bottom), the
remote did nothing and no UART byte appeared.  The cause is not the console and
not the register read, it is a defect in the payload itself:

> **`jal` to a label inside the payload does not survive the hook.**  The
> payload is assembled at address 0 and copied verbatim into the cave, so
> `jal dump`/`jal paint`/`jal pstr`/`jal dumpblock` are encoded as
> `jal (section_offset >> 2)` - `llvm-readobj -r` still lists six `R_MIPS_26`
> relocations, and the built `.bin` really does hold targets `0x26C`/`0x2AC`.
> MIPS `jal` takes its top four address bits from the delay-slot PC, so the
> call became `jal 0x8000026c`, i.e. physical low DDR, not `0x8096456c`.  The
> first text draw therefore jumped into low memory and the receiver hung before
> any print, which is exactly the observed picture.  `diag_printf` was never
> reached by that build, so the "console blocks in this context" theory is
> unproven (and no longer needed for the diagnosis).

**Rule for every future payload.** Only these control transfers are safe in a
cave: PC-relative branches (`bal`, `beq`, `b`, loop branches), and `jal` to a
real address in `0x80xxxxxx` (the region bits then match the PC).  A call to a
local helper must be built by hand:

```
    addiu   $t9, $s0, helper-base    # s0 = address of the `base` label
    jalr    $t9
    nop
```

`gpiomon2` worked because it had no internal call at all - everything was
inline and the only `jal` went to the OSD API.

### 9.16 FBPROBE2 - report the surface on the OSD instead of the console

`s926_fbprobe2.s` keeps the hook, the cave and the replay of the four prologue
instructions, and replaces every internal `jal` with `jalr` as above.  It also
drops the eCos console and the `0xBE18` register read for this round, so the
only things that can fail are the OSD text API (proven by GPIOMON2) and the
direct pixel write:

* four lines drawn with `0x8064F0A8` itself at `x=10`, `y=80/104/128/152`,
  guarded against re-entry by the cave's guard word, exactly like GPIOMON2:

  ```
  H xxxxxxxx    surface handle from 0x80A05034
  B xxxxxxxx    pixel buffer base, object+0x60
  W xxxx F xx   width, object+0x4C; format index, object+0x50
  C xxxxxxxx    text-call counter
  ```

  Redrawn on the first text call and every 16th afterwards so later UI
  redraws do not erase them.
* then, only on the first call, four rows of colour bars at row 64 of the pixel
  buffer with `pitch = width * 4`.  The paint runs **after** the four lines, so
  if the direct write is what the box objects to the numbers are already
  visible on the frozen screen.
* guards on the paint: handle `< 0x10000000`, pixel base 4-byte aligned inside
  `0x80000000..0x8FFFFFFF`, width `320..2048`.  Otherwise nothing is written.

The `0xBE18` scan is not lost: the vendor display-init code at `0x803D7B60`
reads and writes `0xBE18F0`, `0xBE18340`, `0xBE131360/0xBE131364`, so the block
is alive and readable - it can go back in once the pixel path is proven.

**Build.**

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe2.s -o s926_fbprobe2.o
llvm-objcopy -O binary --only-section=.text s926_fbprobe2.o s926_fbprobe2.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_fbprobe2.bin AZ_S926_V2.35_fbprobe2.bin \
    --at 0x8064F0A8 --cave 0x80964300
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_fbprobe2.bin \
    W25Q64FV_az_america_s926_FBPROBE2.bin
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_fbprobe2.bin` | 4,988,984 | `bcd8ce20eb3e5342c5de2304eb2427423b30b3bb1770ed353f8cbe2121db421e` |
| `W25Q64FV_az_america_s926_FBPROBE2.bin` | 8,388,608 | `d287cf4149373b44419fd72b5838ed265adf5a36cd17c969192a1403cc61bcf7` |

Payload 1032 bytes (cave has 1328), container parity `0xbfe266c1` (OK), stream
3,267,424 -> 3,266,616.  Verified by unpacking: 215 words differ from stock,
first `0x8064F0A8`, last `0x809646C4`; `0x8064F0A8` holds `j 0x80964300`
(`0x082590C0`), the payload is byte-exact, the rest of the cave is stock zeros,
and no word outside the hook word and the payload changed.  The SPI image
differs from stock only inside flash `0x10000`..`0x3D0000`.

**How to read it.** No console is needed: open a text page (`Installation >
Antenna Setting`, USALS Setup, Patch Menu or Priority List) and look at rows
80..152.  `H`/`B`/`W`/`F` are the answers; bars at row 64 mean the pixel buffer
is the visible OSD plane.  If the box freezes with the four lines visible, the
direct write is the problem and the next build should go through the graphics
library instead.

### 9.17 FBPROBE2 result, and FBPROBE3 - paint through the engine

**What FBPROBE2 showed on the TV (2026-11-28).**  Four lines appeared for a few
seconds and were then wiped by the next full-screen redraw; the UART was
unchanged (that build has no console output at all):

```
H 04813D40
B 00000000
W 02D0 F 03
C 00000001
```

Reading it: the handle is valid (`0x04813D40` -> object `0x84813D40`), the
object really is the drawing surface (`+0x4C` = 720, `+0x50` = 3), but
`+0x60`, the pixel buffer base, is **zero**.

**Conclusion: there is no CPU-writable framebuffer behind this surface.**  The
app does not render the UI into RAM and scan it out.  It fills and blits
through the OSD engine (`0x8051F770` -> `0x8046E4F8` -> `0x3E4D78` ->
`0x3E7360`), and `+0x60` is only meaningful for the software-surface class
(`+0x8C` == 1), which this app does not use for the screen.  The earlier plan
of writing pixels at `base + y*pitch` therefore has no address to write to, and
`AZ_S926_V2.35_fbprobe2.bin` correctly painted nothing (its guards rejected a
zero base).  The displayed `B` is not a bug in the probe - it is the answer.

The lines vanished because the probe redrew them only on the first and every
16th text call: a page change repaints the whole OSD, and the counter never
reached 16 again while the new page was static.

**FBPROBE3** (`s926_fbprobe3.s`, 940 bytes) drops the direct write and paints
with the app's own rectangle API instead:

```
0x8051F770(x, y, w, h, colour)      # 5th argument on the caller's stack
```

which takes the same handle from `0x80A05034`, i.e. it goes exactly where the
UI's own fills go.  Everything now runs on **every** text call, so the report
refreshes instead of vanishing:

```
H xxxxxxxx    surface handle             (0x80A05034)
B xxxxxxxx    object+0x60 pixel base     (expected 0)
W xxxxxxxx    object+0x4C width
F xxxxxxxx    object+0x50 format index
C xxxxxxxx    object+0x8C format class   (1 = software/32bpp path)
D xxxxxxxx    object+0x10 device object
R xxxxxxxx    successful rect fills this call (0..4)
V xxxxxxxx    text-call counter
```

lines at `x=10`, `y=64+24*i`, then four colour bands (`x=40`, `w=640`,
`h=40`) at `y=260/320/380/440`: red, green, blue, white, painted with
`0x8051F770`.  `R` counts the returned `1`s, so a silent failure is visible as
`R 00000000` instead of having to guess whether anything was drawn.

**Cave choice (changed).**  Cave `0x80964300` - which was fine for the 1032-byte
FBPROBE2 - now fails with `app container grew to 0x3c0118, which overruns the
next region at 0x3c0038`, although the payload shrank to 940 bytes: more
confirmation that the vendor compressor is not monotonic in payload size.
Caves `0x80964280/0x809642C0/0x80964340/0x80964380/0x80964400` (all inside the
zero run `0x80964240..0x80964830`) build; this image uses `0x80964280`.

**Build.**

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe3.s -o s926_fbprobe3.o
llvm-objcopy -O binary --only-section=.text s926_fbprobe3.o s926_fbprobe3.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_fbprobe3.bin AZ_S926_V2.35_fbprobe3.bin \
    --at 0x8064F0A8 --cave 0x80964280
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_fbprobe3.bin \
    W25Q64FV_az_america_s926_FBPROBE3.bin
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_fbprobe3.bin` | 4,988,984 | `15c0563e9b575e2eefeb513d381db2ba5b55b251f20fce0676e76e673322ac7b` |
| `W25Q64FV_az_america_s926_FBPROBE3.bin` | 8,388,608 | `632a8330bb921e1a28864693c2f9b5d276d42a59b389ba6c67bbb1f98b19a11b` |

Container parity `0x2f1f515a` (OK), stream 3,267,424 -> 3,267,080.  Verified by
unpacking: 176 words differ from stock, all inside the hook word
`0x8064F0A8` (holds `j 0x80964280`, `0x082590A0`) and the payload range
`0x80964280..0x8096462C`; the payload is byte-exact and the rest of the cave is
still stock zeros.

**How to read it.**  Open any text page.  Expected: `R 00000004` and the four
bands, with `D` non-zero and `C` the class.  Then:

* `R 00000004` + bands visible -> the engine path works and is callable from
  the text API; the next step is a single full-screen blit from our own buffer.
* `R 00000004` + no bands -> the fills report success but land on a different
  layer; the `0xBE18` register scan (9.15) goes back in to find the plane the TV
  actually scans.
* `R 00000000` -> the handle/format rejects our colour, or the fill needs a
  different argument layout; the `D`/`C` values tell which surface it wanted.
* box frozen with the numbers visible -> the rect API deadlocks inside the text
  renderer; then blits have to come from a different hook.

### 9.18 FBPROBE3 result, and FBPROBE4 - what `R` actually meant

FBPROBE3 ran on the box.  `fbout2.txt` reads

```
H 04813D40
B 00000000
W 000002D0
F 00000003
C 00000009
D EBC04000
R 00000000
V 00000002
```

**`V` is the text-call counter, nothing else.**  It starts at 1 on the first
call of the hooked routine and goes to 2 on the second, which is exactly what
was seen.  So the important message is not the number but its size: the routine
at `0x8064F0A8` is a one-shot text draw that ran **twice** in total on that
screen.  The full-screen repaints that wipe the report do not go through this
entry point at all.  Hooking it can never produce a picture that survives a
refresh; it can only sample state.

**`R 00000000` is success, not failure.**  The wrapper the probe called,
`0x8051F770`, ends with

```
8051f7c0: lw   $ra, 0x28($sp)
8051f7c4: sltu $2, $zero, $2        # 1 if 0x8046E4F8 returned nonzero
8051f7c8: jr   $ra
```

and `0x8046E4F8` returns an **error code**: `2` = engine flag at `0x809FFDAC`
is not 1, `4` = w or h is zero, `6` = rectangle out of bounds, `0xB` = object
canary (object+8) does not equal the handle, and otherwise the return of
`0x3E4D78`, which is 0 on success.  Counting the returned `1`s therefore
counted *errors*.  `R 00000000` means all four fills passed every gate and the
engine accepted them.

Also worth noting from the same dump: `C` and `D` are `1`/`00000000` on the
first call and `9`/`EBC04000` on the second, so the descriptor at
`0x84813D40` is not the same object over time - the UI re-points the surface
between the two calls.

So the remaining question is not "does the API accept a rectangle" (it does)
but "does what it accepts reach the scanned plane".  FBPROBE4 asks that
directly.

**FBPROBE4.**  Instead of the wrapper it calls `0x8046E4F8` itself, argument
layout from the wrapper body:

```
a0 = handle (0x80A05034), a1 = x, a2 = y, a3 = w
0x10(sp) = h, 0x14(sp) = colour, 0x18(sp) = 0, 0x1c(sp) = 1,
0x20(sp) = 0, 0x24(sp) = 0
```

and paints **one full-screen rectangle** (0,0,720,576, magenta) on every text
call, then draws a seven-line report on top:

```
H xxxxxxxx    surface handle                  (0x80A05034)
E xxxxxxxx    raw error code from 0x8046E4F8  (0 = accepted)
C xxxxxxxx    object+0x8C
D xxxxxxxx    object+0x10
G xxxxxxxx    0x809FFDAC engine-ready flag    (must be 1)
R xxxxxxxx    object+8 canary                 (must equal H)
V xxxxxxxx    text-call counter
```

**Build.**

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe4.s -o s926_fbprobe4.o
llvm-objcopy -O binary --only-section=.text s926_fbprobe4.o s926_fbprobe4.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_fbprobe4.bin AZ_S926_V2.35_fbprobe4.bin \
    --at 0x8064F0A8 --cave 0x80964280
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_fbprobe4.bin \
    W25Q64FV_az_america_s926_FBPROBE4.bin
```

Payload 884 bytes, no relocations.  Container parity `0x39671117`, stream
3,267,424 -> 3,267,060.  Unpacked and compared with stock: 163 words differ,
all at `0x8064F0A8..0x8064F0AC` (the `j` and its delay-slot `nop`) and inside
`0x80964280..0x809645F4`; payload byte-exact, rest of the cave still zero.

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_fbprobe4.bin` | 4,988,984 | `415cd9b604ccf166a3aa33ef3775c36f657aa4169a94d1002c7cfb504d9b9ce7` |
| `W25Q64FV_az_america_s926_FBPROBE4.bin` | 8,388,608 | `55cb8f7ec23fa3be6aa2ae32d9c1206c450065aeeb8db38a32c7d8742b6ad13a` |

**How to read it.**

* whole picture turns magenta -> the fill reaches the scanned plane; the only
  problem left is *when* we paint, so the next build moves the paint to a later
  hook.
* bands still show only the seven lines, `E 00000000`, `G 00000001`,
  `R` equal to `H` -> the engine accepted the fill and it lands on a plane the
  TV does not show; then the `0xBE18` register scan (9.15) is the way to find
  the plane actually being scanned.
* `E 00000002` -> the engine-ready flag was not 1 at our call time; `E 0000000B`
  -> our object decode is wrong even though the fields look plausible.
* box frozen -> calling `0x8046E4F8` from the text renderer deadlocks on the
  graphics lock `0x46B8C8`; the paint then has to move to another hook.

### 9.19 FBPROBE4 result - the text hook cannot call the library, and FBPROBE5

**Result: the box froze again**, on the standby clock screen with `22:00` at
the bottom and nothing else drawn.  That is the last bullet of 9.18, and the
reason is in the fill itself, not in the arguments.

**Why it hangs.**  `0x8046E4F8` brackets everything it does with the surface
lock:

```
8046e5fc: lw   $4, 0x14($21)     # lock id, from the surface object
8046e600: jal  0x46b8c8          # acquire
   ... clip, 0x3E4D78 x N, 0x46D4D8 ...
8046e7dc: jal  0x46b908          # release
```

and `0x46B8C8` does `lw $4,8($4)` then `jal 0x4145E8` with `a1 = -1`, i.e. it
waits **forever** for the semaphore.  The text draw path holds that same lock
(`0x8066xxxx` / `0x8067xxxx` take `0x46B8C8` around their own surface work), so
a fill issued from the `0x8064F0A8` hook waits on a lock its own task already
owns: a straight self-deadlock.  Nothing is wrong with the fill arguments -
`E 00000000` was already known from 9.18 - the *context* is unusable.

Rule for the rest of this work: **no graphics-library call from inside the
text renderer.**  Either paint from a context that does not hold the surface
lock, or write the pixels yourself.

**FBPROBE5.**  Hooks the single exit of the unlock helper instead:

```
8046b93c: jr    $ra
8046b940: addiu $sp, $sp, 0x18
```

That address has exactly one incoming branch (`0x8046B920`, the early-out) and
is reached along every path, so it is a safe single exit.  The hook overwrites
those two words, so the payload undoes the `0x8046B908` frame itself
(`$sp += 0x18`), saves `$v0` (that helper's return value), runs, and returns
with `jr $ra`.

Behaviour, per released lock:

* at unlock counter 40 - draw the report **only** (no fill).  This proves the
  new hook runs and is safe, and puts the field values on screen even if the
  later fill hangs.
* at counter >= `nextfill` (starts at 200, +200 each time) - one full-screen
  magenta fill through `0x8046E4F8`, then the report.  At that instant the lock
  has just been released, so the fill takes a free lock.

Report, x=10, y=64+24*i:

```
H xxxxxxxx    surface handle                 0x80A05034
W xxxxxxxx    object+0x4C width              (720 = sane surface)
C xxxxxxxx    object+0x8C format class
G xxxxxxxx    0x809FFDAC engine-ready flag   (must be 1)
R xxxxxxxx    object+8 canary                (must equal H)
F xxxxxxxx    raw fill result                (0 = accepted)
V xxxxxxxx    unlock counter
```

A re-entry guard covers the fill and the report, because both take the surface
lock and therefore re-enter the hooked exit; nested entries just return.

**Build.**

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe5.s -o s926_fbprobe5.o
llvm-objcopy -O binary --only-section=.text s926_fbprobe5.o s926_fbprobe5.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_fbprobe5.bin AZ_S926_V2.35_fbprobe5.bin \
    --at 0x8046B93C --cave 0x80964280
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_fbprobe5.bin \
    W25Q64FV_az_america_s926_FBPROBE5.bin
```

Payload 840 bytes, no relocations.  Container parity `0x2b4c3477`, stream
3,267,424 -> 3,267,700.  Unpacked and compared with stock: 151 words differ,
only `0x8046B93C..0x8046B940` (the `j` and its delay-slot `nop`) and inside
`0x80964280..0x80964544`; payload byte-exact, the rest of the cave still zero.

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_fbprobe5.bin` | 4,988,984 | `c26fe3c87ce01f0a5db82a6a8eb8340405a991dcb8389d62413f2e0ec3213d08` |
| `W25Q64FV_az_america_s926_FBPROBE5.bin` | 8,388,608 | `d756faa4ebb2cc2d645589d07841c0817108ea9935fd6d72741f857cec56e312` |

**How to read it.**

* report appears, `V` climbs past 40, and at `V` ~200 the whole picture goes
  magenta -> the fill was only blocked by the lock; painting from an unlocked
  context works, and the next step is to move the paint to a per-frame hook.
* report appears but the box freezes at the fill (`V` will read 200 or just
  past it) -> the lock was not the blocker; the wait is inside `0x3E4D78` or
  the engine it drives, and the `0xBE18` register scan is the next move.
* nothing appears and the box behaves normally -> `0x8046B908` is not called
  on the screens being viewed; then the hook has to move to a path that is.
* nothing appears and the box freezes immediately -> the exit hook itself is
  unsafe (it runs from more contexts than expected); back it out and hook the
  unlock *call site* inside one known caller instead.

## 9.58  v11–v15 on the box: every FS hook is fatal, so we pivot to a non-FS decoder (2026-12-01)

### Hardware results

- **v11** (`W25Q64FV_az_america_s926_OPENWATCH11.bin`, fopen entry `0x8066ADF0`, replay of the displaced `move $5,$4` only): hung at 22:00. Root cause was the destroyed delay-slot `jal 0x80669d70` at `0x8066AE10` (make.py zeroed it and v11 never re-issued it), so fopen's internal call was skipped.
- **v12** (`W25Q64FV_az_america_s926_OPENWATCH12.bin`, same site, now replaying *both* the displaced `move $5,$4` and the delay-slot `jal` as a `j` with `$ra` pre-set to `0x8066AE14`): **hangs at 22:00** (reported 2026-12-01). The replay is correct, yet the box still dies. Conclusion: running our code *inside* `fopen()` is fatal in this context regardless of the replay — re-entrancy/calling context, not a missing instruction.
- **v13** (call site `0x806AAEEC`, path copy + replay): hung at 22:00.
- **v14** (call site `0x8057D0A0`): hung at 22:00.
- **v15** (minimal count-only at `0x806AAEEC`, no path copy): boots, no hang, shows `V:13` (stale label — source still writes `'1'`/`'3'`) and `F:00000000`. The call site is never reached in the observed flow.

### What this settles

1. `fopen()` entry (`0x8066ADF0`) and its call sites are **not** usable observation points — every variant either hangs or never fires. The earlier conclusion (v10) stands: hooking FS entry/context is fatal here.
2. The paint hook (`0x8051F770`, gated, DRAWLIVES-style guards) remains the only safe output channel, and the payload cave `0x80A68000` is intact.
3. Therefore the next strategy is the one already proposed: hook a **non-FS** function that runs in a normal/paint-safe context when the USB Menu opens a file — the image/JPEG decoder.

### Image-decoder reconnaissance (initial)

JPEG/photo strings are present in `work/v235_app.bin`:

- `_IMG_HwJpeg_McuDec_Coefficients_iDCT Timeout !!!!!!!!!!!!!!!!!!! ` at `0x80916E24`
- `jpg type` at `0x8091874C`
- `Photo View Mode` at `0x8092FA3C`, `Multi Pictures` at `0x80932740`, `Thumbnail` at `0x8092FA5C/6C/7C`
- `JPEG_HW` / `JPEG_SW` at `0x80972888/90`, `JPU0` in the driver pool
- `/dev/usbmass%ld/%ld/0` path format at `0x8091727C`

**None of these addresses have direct `lui`/`addiu`/`ori` references** (xref/findref both return 0 hits), and none are stored as pointers anywhere in the image. They are reached through the SDK's string-ID tables (language tables at `0x80A06DC4`, `0x80A082A0`, …), i.e. by numeric string ID, not by address. So the decoder entry cannot be found by address xref; it must be located by (a) the JPU hardware register base it programs, (b) SDK call patterns, or (c) observing which functions fire while the USB Menu is on screen.

First concrete lead: `0x80409580` (a small JPU-layer info helper) references the string table at `0x80911290/12A8` (`_LAYER_JPU_SCALE` region); and helpers around `0x8066FCA0` reference `JPEG_HW`/`JPEG_SW` (`0x80972888/90`) and `/INFO.RCD`. These are display/info helpers, not the decode entry, but they confirm the JPU path is live in this build.

### Next step

Build the next probe as a **count-only, no-dereference** hook (v10 discipline) on the most promising JPU/decode candidate, with the same three paint gates and one readout line, so a hang tells us "that site is fatal" and a rising counter tells us "that site fires in the USB Menu flow". Candidate selection requires one more static pass over the JPU register base and the SDK's function-pointer tables; the decoder entry is expected to be reached through those tables rather than by direct call.
## 9.5  through 9.14 — GPIO / pad investigation (reconstructed from conversation memory, 2026-12-01)

> NOTE: These sections were part of the uncommitted working copy of this report
> and were accidentally destroyed during the 2026-12-01 session. They are
> reconstructed here from the conversation record. Wording may differ from the
> original but the technical content, numbers and conclusions are preserved.

### 9.5  What this means for pin reuse

- Free GPIO use is possible on the `0xBD0B0000` banks, but you must know which pad is bonded to what — the app image does not contain a readable pin/pad table, and `0xBD0B0000` writes only take effect on pads whose pinmux already selects GPIO mode.
- Tuner pads: dedicated function, not usable as GPIO without changing pinmux (and it would kill tuning).
- Card slot: 3-4 signal pads plus card-detect; giving up the reader frees them, but they are ISO-7816 pads (3.3/5 V, series resistors, pull-ups), and whether the SoC route is a hardware ISO-7816 block or bit-banged GPIO is still open.
- To settle 9.4/9.5 the next concrete step is runtime, not static: hook a function that is known to run (the OSD text renderer used by the patched strings) and dump/scan the GPIO banks from the payload.

### 9.6  Runtime GPIO probe (built, not yet flashed)

`AZ_S926_V2.35_gpiomon.bin` / `W25Q64FV_az_america_s926_GPIOMON.bin` reuse the working OSD-text hook at `0x8064F0A8` (cave `0x80964240`, 472-byte payload `s926_gpiomon.s`). Once the UI is up, every 4th text draw updates one GPIO bank and advances to the next, so all eight banks cycle about every 32 draws:

```
0 xxxxxxxx      bank 0 input register, x=10 y=80
1 xxxxxxxx      bank 1, y=104
...
7 xxxxxxxx      bank 7, y=248
```

The payload only reads `0xBD0B0004 + 0x38*n`, so no pad is driven and no direction/output register is written. It reads the banks itself instead of calling the SDK's pin API, so it works without a driver handle. The UI string table is left stock: anything that appears on screen comes from this payload.

Firmware check: `parity` = `0xef756984` OK, decompressed app differs from stock only at the hook word and the cave, and the payload was exercised in Unicorn (one bank per call, correct lowercase hex, `$sp` balanced, bank index wraps 7 -> 0).

**First hardware result (2026-11-26): nothing on screen at boot.** That is expected, not a sign that the pins have to be driven: all 21 call sites of the hooked API live in the menu/banner renderer (`0x8052xxxx`-`0x8055xxxx`, reached through the display task `0x8051B268` that the boot path starts at `0x803D3A54`), so the payload only runs while the receiver is drawing its own UI text - the plain TV picture draws none. The `64`-call warm-up in `s926_gpiomon.s` also delays the first paint. `s926_gpiomon2.s` (460 bytes) is the same probe without the warm-up (draws from the 8th text call, one bank per call, all eight lines filled within eight draws) and ships as `AZ_S926_V2.35_gpiomon2.bin` / `W25Q64FV_az_america_s926_GPIOMON2.bin` (SHA-256 `c26e5d527fe7d69151a6b8cf903f55c85014cf3fdc96ddb99691d3ef03b26825`, parity `0xb9214eee` OK, served app differs from stock only at the hook word and the cave).

Static confidence for eight banks: the pin dispatcher at `0x80402318` rejects `a0 >= 8` and indexes an 8-entry jump table at `0x808D137C`, and pins are `bank*32 + bit` over the C,P,S,L,D,H,A,DSI pad groups.

### 9.7  First hardware reading (2026-11-26, unit flashed with GPIOMON2)

The table does render, but only on the pages that call the hooked text API: `Installation > Antenna Setting`, `USALS Setup`, `Patch Menu`, `Priority List`. Plain TV and the other menus draw no text through `0x8064F0A8`, so the overlay is invisible there. That matches the 21-call-site analysis in 9.6 and is the final confirmation that the hook works.

One snapshot supplied by the operator (`pin_changes.txt`), card-detect switch connected and held:

```
C  (bank 0)  7E0400FF   bits 0-7, 10, 25-30
P  (bank 1)  00000000   none
S  (bank 2)  00000000   none
L  (bank 3)  07B807B8   bits 3,4,5,7,8,9,10,19,20,21,23,24,25,26
D  (bank 4)  2460BB14   bits 2,4,8,9,11,12,13,15,21,22,26,29
H  (bank 5)  00000015   bits 0,2,4  (flat pins 160,162,164)
A  (bank 6)  000000F3   bits 0,1,4,5,6,7
```

Bank 7 (DSI) is missing from the capture; its line is the last one painted (`y = 248`) and may be clipped at the bottom of the OSD area or erased by the menu repaint. `P` and `S` read all-zero (nothing bonded / nothing driving).

Two things this snapshot cannot do by itself: it is one state only, so the switch bit cannot be isolated (a card-detect contact must move exactly one bit; the other banks must stay put). A second capture with the switch in the opposite position, or just the name of the digit that flips, settles it.

C2/C3/C7 showed no activity on a meter. Expected: the CA stack keeps the ISO-7816 interface idle (no clock, RST low, I/O released) until it actually runs a card session - i.e. on a scrambled channel or in a CA/smart-card page - and a 3.3-5 MHz clock reads as a near-constant DC level on a multimeter anyway. If the reader is bit-banged from this GPIO block, one digit in one bank will look unstable while a card session runs; if every digit is rock steady, the ISO pads are dedicated function pads outside `0xBD0B0000` (same conclusion as the tuner in 9.3) and only card-detect is ours to use.

Switch found on the GPIO block => the drive test is built for that single bank and bit, never for a blind sweep.

### 9.8  Full 8-bank capture and the direction probe (GPIOMON3)

Complete snapshot from the operator (card-detect switch connected):

```
C   (0)  7E0400FF      L (3)  07B807B8      H (5)  00000015      DSI (7) 00000000
P   (1)  00000000      D (4)  2460BB14      A (6)  000000F3
S   (2)  00000000
```

`P`, `S` and `DSI` read all-zero (nothing bonded / nothing driving). Live pad groups are `C`, `L`, `D`, `H` and `A`.

Operator observations: zapping channels moves several bits at the same time in more than one bank (tuner/demod/panel traffic - those pads are in use), while the card switch moves bits one at a time.

An input word alone cannot answer "can I drive this pad": it does not say whether the pad is an output, and writes only land on pads whose pinmux already selects GPIO. The out-enable register at `+0x00` (write site `0x80402308`, read site `0x804022f0` reads `+0x04`) does answer the first half. `GPIOMON3` is `s926_gpiomon2.s` extended to print both words per bank:

```
0 iiiiiiii dddddddd     i = input level, d = out-enable (1 = firmware drives it)
...
7 iiiiiiii dddddddd
```

Build: `s926_gpiomon3.s` (600 B) -> `s926_gpiomon3.bin` -> `AZ_S926_V2.35_gpiomon3.bin` (parity `0xb53ea25b` OK) -> `W25Q64FV_az_america_s926_GPIOMON3.bin` (SHA-256 `970f4ffd835f5c52da48deba7e7dc29ce4b399f1caa39cbbb68387f8aeb992fe`). Verified: served app differs from stock in 91 runs / 297 bytes, first `0x8064f0a8` (= hook word `0x08259090`, `j 0x80964240`), last `0x809643e7`, payload byte-exact at the cave, rest of the cave untouched.

Reading: a `d` bit of 1 means the firmware already owns that pad (do not steal it). `d` = 0 plus a bit that never moves means an idle input and the best reuse candidate; the final proof is still write + meter.

### 9.9  Direction words: what the firmware owns (2026-11-26)

> SUPERSEDED - see 9.12. The two words printed by GPIOMON3 are not an input word and an out-enable word; they are the panel controller's last command word and its status word. Everything derived below from them, and the `e & ~d` interpretation in 9.11, is void.

Second capture, now `n iiiiiiii dddddddd` (`i` = input level, `d` = out-enable):

```
0 7E0400FF 7E40AA00      4 2460BB00 000000A1
1 00000000 000004C6      5 00000015 00000080
2 00000000 00000000      6 000000F3 00000001
3 07B807B8 00000000      7 00000000 00000000
```

`d` = 1 means the firmware has that pad's output driver enabled, i.e. the pad belongs to the firmware. Only 21 pads are driven in the whole 256-pad space:

| bank | group | driven bits (`d`) | not driven | of those, input reads 0 |
|------|-------|-------------------|-----------|--------------------------|
| 0 | C   | 9,11,13,15,22,25,26,27,28,29,30 | 21 | 12: 8,10,12,14,16,17,19,20,21,23,24,31 |
| 1 | P   | 1,2,6,7,10                      | 27 | 27 |
| 2 | S   | -                               | 32 | 32 |
| 3 | L   | -                               | 32 | 18: 0,1,2,6,11,12,13,14,15,16,17,18,22,27,28,29,30,31 |
| 4 | D   | 0,5,7                           | 29 | 19 |
| 5 | H   | 7                               | 31 | 28 |
| 6 | A   | 0                               | 31 | 26 |
| 7 | DSI | -                               | 32 | 32 |

The other column is just as informative: pads that are not driven but read 1 (`C` bits 0-7 and 18, `L` bits 3,4,5,7,8,9,10,19,20,21,23,24,25,26, `D` bits 8,9,11,12,13,15,21,22,26,29, `H` 0,2,4, `A` 1,4,5,6,7) are held high by something on the board - a key matrix, a detect contact, an interrupt line, a chip's output. They are in use even though the SoC is not driving them, so they are the worst candidates. The best candidates are the 194 pads that are neither driven nor pulled high.

`d` alone still does not prove a pad is usable: the out-enable bit only has an effect if that pad's pinmux selects GPIO. That is what section 9.11 measures.

### 9.10  "Disable the smartcard and the tuner to get all pins" - what that can and cannot buy

It cannot buy the tuner pins. The tuner/demod sits on the 2WS bus (`0xBD080000`) and the SDK I2C controllers, and those pads are dedicated function pads muxed outside `0xBD0B0000` (9.3). "Disabling" the tuner in firmware stops the traffic; it does not hand the pad back, because pad ownership is set by the pinmux, not by which driver is running. The same is true of the smart-card pads: the driver pool has no ISO-7816 controller (9.4), so the reader is either bit-banged through this GPIO block or wired to fixed-function pads, and in both cases stopping the CA stack only ends the traffic.

Even if the pinmux were flipped, those nets are still routed to the tuner chip and the card connector. An output would drive the tuner's input pin (usually harmless, but the tuner keeps loading the net), and you still cannot route the pad to a new connector - the pad is under the SoC, not on a free header.

What "disabling" does buy is real, just smaller: every pad the firmware stops touching becomes a pad you can drive without a fight, and the CA/tuner tasks stop polling pins (which removes spurious reads of your new inputs). That is worth doing after the usable set is known, not instead of measuring it.

So the practical goal is not "all 256 pads": it is the subset that is (a) in GPIO mode, (b) not driven by the firmware, (c) not held by another chip. (c) came out of 9.9, (b) too; (a) is measured next.

### 9.11  GPIOTEST - does the pad follow the latch?

> SUPERSEDED - see 9.12. The hardware run returned `e = 00000000` for all eight banks, which 9.12 explains: there is no 32-pad latch behind `0xBD0B0000 + 0x38*n` to follow.

Payload `s926_gpiotest.s`, same hook `0x8064F0A8`, same cave `0x80964240`. One bank per OSD text call:

```
0 eeeeeeee dddddddd      e = pads that followed the latch (GPIO mode, free)
...                      d = out-enable word (firmware-driven pads)
7 eeeeeeee dddddddd
```

Per pad with `d` bit = 0:

```
dir |= mask;  latch |= mask;  read in  -> hi
              latch &= ~mask; read in  -> lo
dir &= ~mask; latch = original
echo bit = (hi == 1) && (lo == 0)
```

i.e. the pad is driven for a few hundred nanoseconds, both levels are read back, and the original `dir`/`latch` values are written back. A `1` in `e` means the pad really is a GPIO output and nothing is fighting it. A `0` means either the pinmux selects another function (the usual case for tuner/CA/video pads) or something on the board holds the net - both mean "do not use".

Contention is momentary by construction, so this is not the blind sweep that was ruled out; nothing stays driven after the call.

Build: `s926_gpiotest.bin` 756 B -> `AZ_S926_V2.35_gpiotest.bin` (parity `0x6316b930` OK) -> `W25Q64FV_az_america_s926_GPIOTEST.bin` (8,388,608 B, SHA-256 `df6e39f5ec4b87fa22a531f706480c262ebc25f67707f75952c2ddc2cf6370f1`). Verified: 115 runs / 392 bytes vs stock, first `0x8064f0a8` (`d8ffbd27` -> `90902508`), last `0x80964483`, payload byte-exact at the cave.

Reading the result: the `e` word is the usable-pad map of that bank. Compare it with the `d` word; `e & ~d` is the set of pads that are GPIO-mode and free. Then, to make sure a pad is not the card reader, open a CA page or insert a card and check that its `d` bit does not appear - if the CA stack bit-bangs the reader, the reader pads switch to output only during a card session.

### 9.12  Correction: `0xBD0B0000` is the panel controller, not a 256-pad GPIO array

Third capture (`pin_changes_3.txt`, `n eeeeeeee dddddddd`):

```
0 00000000 7E40AA00      4 00000000 000000A1
1 00000000 000004C6      5 00000000 00000080
2 00000000 00000000      6 00000000 00000001
3 00000000 00000000      7 00000000 00000000
```

The `d` column is byte-for-byte the `d` column of 9.9 and the `e` column is uniformly zero. That is not "no pad follows the latch": it is the same two registers read again, and the momentary drive never reached anything because `+0x00`/`+0x04`/`+0x08` are not direction/level/latch registers.

**Proof that `+0x00` holds a command word.** `0x80401248` takes one flag, builds the literal `0x7E40AA00` (flag set) or `0x7E405500` (flag clear) and calls `0x80401228` -> `0x80402308`, which is `sw $4, 0($0xBD0B0000)`. The `d` word captured on every run, `0x7E40AA00`, is that literal read back - the register returns what was last written to it.

**Proof that `+0x04` is a protocol response, not pad levels.** The app reads it (`0x804022f0`) into a stack slot and feeds the word to `0x80401280`, a decoder that dispatches on the top byte (`0x7E`) and then on the second byte (`0x02`, `0x04`, `0x09`, `0x0F`, `0x40`, `0xF0`, `0xF1`, ...), with a 41-entry handler table at `0x808D12D8`. `0x80401418` builds the outbound word the same way: `0x7E000000 | (reg << 16) | (arg << 8) | arg`. The captured input word, `0x7E0400FF`, carries the same `0x7E` prefix. So the block is a command/response interface, and `0x7E` is its opcode class.

**What the block actually is.** A front-panel (display + key + lamp) controller:

| offset | meaning | evidence |
|--------|---------|----------|
| `0x00` | command word (`0x7E....`) | `0x80402308` write site; `0x80401248` literal |
| `0x04` | status/response word | `0x804022f0` read, decoded at `0x80401280` |
| `0x08` | control flags, bit 0 and bit 8 | `0x80402270`/`0x80402290`, `0x804022d0` |
| `0x10` | display on / brightness, `value << 7` | `0x8041F0B0` |
| `0x14` | display timing (`0x0783xxxx`, `0x2387`) | `0x8041F050` |
| `0x18`,`0x1C` | display enable bits | `0x8041F0F0`, `0x8041F130` |
| `0x90`,`0x94`,`0x98` | 7-segment nibble ports (4 digits x 3 bits) | `0x8041EE70` |
| `0x9C` | 12-bit lamp/relay latch, `n < 12`, RMW set/clear | `0x8041ECF0` |
| `0xA0` | 12-bit line register, bit test, `AND 0xFFF` (read as a pin level; not a key word - 9.23) | `0x8041EE18` |
| `0xA4` | 12 packed level/PWM fields (shift/width from table `0x80A0BAA0`, 3 bytes per channel) | `0x8041ED38` |
| `0xA8` | flag register, set/clear by mask | `0x8041EC80`, `0x8041ECA0` |
| `0xAC` | plain word register, read/write | `0x8041ECC0`, `0x8041ECD8` |

Stage-1 has the same 12-bit helpers at `0x8000A3E8` (write `0xBD0B009C`) and `0x8000A430` (write `0xBD0B00A0`), both with `sltiu $2,$4,0xc` - twelve channels, exactly.

The SDK "GPIO" driver on this die is a thin pin-owner layer in front of this block: `0x803F7010` initialises 20 line descriptors of 16 bytes at `0x80ACC958`, task `0x803F7B20` walks them, and the actual set/get ends in the 12-bit helpers above (`0x8041ECF0`, `0x8041EE18`), with the pin index checked against `0x29`. There is no 32-bit-per-group direction/latch array here.

**Consequences.**

- There is no 256-pad array and therefore no "194 free pads"; 9.9 and 9.11 are void. `GPIOTEST`'s all-zero echo is the correct result and it confirms this model rather than contradicting it.
- The real reusable resource on this block is the **12 lamp bits at `0x9C`** (plus the 12 level fields at `0xA4`). A S926 front panel is a 4-digit 7-segment display plus a few keys, so most of the twelve are very likely unconnected or spare - and the three unused pins on the display connector, two of which reach the SoC through a resistor pack, are exactly the sort of net a spare lamp/key line would be on.
- Those pins are output-only lamp sinks/sources driven by the panel block, not general-purpose bidirectional pads; the pinmux for them is not exposed by any register the firmware touches.

### 9.13  PANELTEST - dump the block and sweep the twelve lamp bits

`s926_paneltest.s` -> `s926_paneltest.bin` (743 B), same hook (`0x8064F0A8`) and cave (`0x80964240`). Every OSD text call paints, most important line first (the bottom of the OSD area can be clipped, 9.8):

```
LAMP ALL ON      or LAMP ALL OFF
9C XXXXXXXX      <- also written by the payload
A0 XXXXXXXX
90 XXXXXXXX
94 XXXXXXXX
98 XXXXXXXX
A4 XXXXXXXX
A8 XXXXXXXX
```

and forces `0xBD0B009C` to `0xFFF` for 2048 text calls, then to `0x000` for the next 2048, so a multimeter on a spare connector pin sees a long static window in each state while the last line says which state is active. A pin that follows that line is one of the twelve lamp outputs.

Build and verify:

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_paneltest.s -o s926_paneltest.o
llvm-objcopy -O binary --only-section=.text s926_paneltest.o s926_paneltest.bin
python3 s926fw.py --zip2006 zip2006.exe hook AZ_S926_V2.35_UP_20-01-2024.bin \
    work/v235_app.bin s926_paneltest.bin AZ_S926_V2.35_paneltest.bin \
    --at 0x8064F0A8 --cave 0x80964240
python3 s926fw.py spi W25Q64FV_az_america_s926.bin AZ_S926_V2.35_paneltest.bin \
    W25Q64FV_az_america_s926_PANELTEST.bin
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_paneltest.bin` | 4,988,984 | `3c89976aa6ebd9b169cc45d6be34704789ec80d385ad09b3b974ff59124a81e0` |
| `W25Q64FV_az_america_s926_PANELTEST.bin` | 8,388,608 | `ca881230d1c173d1978b7b238a380c7d3b5ab8af7165e141e42d739f9fb65b55` |

Container parity `0xc5f1bacf`. Verified by unpacking the built container and diffing against `work/v235_app.bin`: 398 bytes differ, first `0x8064F0A8` (`d8ffbd27` -> `90902508`, `j 0x80964240`), last `0x80964525`, the 743 payload bytes are byte-exact at the cave and the rest of the cave is untouched.

Size limit: the app container is spliced into a fixed region, so the recompressed stream must not exceed the stock 3,267,424 bytes (`hook` errors with `app container grew to ..., which overruns the next region`). 763 bytes of payload overflowed by 4 bytes; 743 fits (3,267,380).

How to read it: note the value of `9C` and the last line, put the meter on each of the three spare connector pins against ground, and record the level in both states. A pin that is high in `LAMP ALL ON` and low in `LAMP ALL OFF` is lamp bit *n*; `9C` tells you which bits the firmware itself keeps set (those are in use), and a bit that never appears in `9C` on any menu page is free.

### 9.14  I2CKEY - send key events out on the tuner bus

Goal: with an Arduino on the demod's SDA/SCL, learn which remote/panel button was pressed without decoding the IR receiver at all.

**Panel event queue.** `0x80401280` decodes the panel controller's `0x7E..` words and pushes two classes into a 16-entry ring with `0x80400AA0(word)`:

| reg byte | action |
|----------|--------|
| `0x02` | `0x804013C4` pushes the whole word, clears a flag at `0x80A09D89` |
| `0x04` | `0x8040136C` pushes the whole word |

`0x80400AA0` is a 15-instruction leaf function - no calls, no stack.

### 9.55  through 9.57  openwatch v8–v10 on the box (reconstructed summary)

- **v8** dropped the DRAWLIVES8 draw guards and went black; the guards are mandatory (v9 adds them back).
- **v9** (`0x80770538` `open()` hook) fatal: KSEG0-only guard let unmapped KSEG0 pointers fault inside `open()`. The app's `open()` is also entered very early, before the gated paint can confirm anything.
- **v10** (count-only `open()` hook, no dereference, no stack frame of its own, only `$t6/$t7/$t8` touched): still died. Conclusion: hooking `0x80770538` at all is fatal in this context. Abandon the watcher and observe from a different site.

Build artefacts recorded at the time: payload `s926_openwatch10.bin` 640 B (64-byte leading phase shim, k=6) SHA-256 `d4d93ef0c1ba4a723de35ad24bebf2b872e5626d69b9678507a4c7e558a6ae53`; container `AZ_S926_V2.35_openwatch10.bin` 4,988,984 B, parity `0xF19C3D56` stored == computed, stream 3,266,548 B (876 B under the 3,267,424 limit). Verified offline (`work/v10/verify.py`): hooks `0x80770538` -> `0x80A68018` and `0x8051F770` -> `0x80A6806C` with nop delay slots, delay service stock, payload byte-exact at `0x80A68000` ending `0x80A68280`, 398 differing bytes all inside the two hooks and the blob. SPI image `W25Q64FV_az_america_s926_OPENWATCH10.bin` 8,388,608 B SHA-256 `fa12577232d1a98b7a0eb9bbe6a3a1ec796d53e09f752fc5a38ee4554a95214d`.

Readout definition for v10: `V:10 O:xxxxxxxx P:xxxxxxxx` where `O` = open() calls and `P` = calls whose `a0` is in KSEG0 (0x80000000..0x81FFFFFF). Cases: O climbing & P close to O => string read was the fatal part (next step bounded read); O climbing & P:00000000 => args are not pointers, `0x80770538` is not `open` (next target `fopen` `0x8066ADF0`); O:00000000 => entry not called on boot/GUI path; box dies again => hooking `0x80770538` at all is fatal.

### 9.56  v11 design (fopen entry hook, replay fix)

v11 abandoned the `open()` watcher and observes the higher-level `fopen()` at `0x8066ADF0` (after the NULL-path check), where the displaced instruction is one `move $5,$4`. v11 hung because its hook zeroed the delay-slot `jal` at `0x8066AE10` and never re-issued it. v12 fixes this by replaying both the displaced `move $5,$4` and that `jal` (as a `j` with `$ra` pre-set to `0x8066AE14`). No FS calls are made by us. Paint: same three gates as v10, one line at (10,270), readout `V:11 F:<fopen calls> U:<usbmass paths>`.

v12 (fopen entry) hangs at 22:00 — see §9.58. v15 (minimal count-only at call site `0x806AAEEC`) boots with `V:13` (stale label) and `F:00000000` (call site never hit in observed flow).


## 9.59  v16/v17: stop hooking FS, run our own task (2026-12-01)

After `0x80770538` (`open`) and `0x8066ADF0` (`fopen`) proved fatal as *hook
sites*, v16/v17 changed the question: instead of observing the app's FS calls,
create an **own thread** from the first gated paint and let *it* do the file I/O.
The paint hook stays the only entry point (the one channel that has never
killed the box); the new thread starts with a clean, normal context.

### Call semantics corrected

| address | function | signature |
|---|---|---|
| `0x8066ADF0` | `fopen` | `(path, mode)`; `"r"` -> flags 1; returns fd or `-1` |
| `0x8066B2A8` | `fread` | `(buf, size, count, fd)` |
| `0x8066B278` | `fwrite` | `(buf, size, count, fd)` |
| `0x8066AF18` | `fclose` | `(fd)` |
| `0x8066B438` | path -> size | `(path)` |

v16 used `0x8066B278` (fwrite) as the read call; v17 corrected it to
`0x8066B2A8`. `0x8066B278` wraps `0x4647C8 -> 0x771240` (the op=2 write path of
`0x771010`), `0x8066B2A8` wraps `0x4647A0 -> 0x771210` (op=1, read).

### Task create

`0x8046BA38(entry, arg, stack_size, priority, [sp+0x10]=name, [sp+0x14]=1)`
returns the thread object, or 0 while the kernel global `0x809FFD9C` is zero
(i.e. the scheduler is not up yet). It masks the priority with `0xff`,
rejects `>= 0x20`, and **clamps anything below 4 up to 4**
(`sltiu $6,$7,4; movz $17,$7,$6`). The 24 create sites in the app use
priorities 5, 8, 9, 12, 15, 18, 20, 24 and 26, with 4/8/16 KB stacks; priority
28 is therefore below every app thread.

### First hardware result

v17 (`W25Q64FV_az_america_s926_USBREAD17.bin`) booted and the own task ran and
drew from itself:

```
V:17 S:0010 P:0000 Q:0001 M:0000
H:00000000 N:00000000 D:00000000
```

`Q:0001` = the thread entry was entered, and that `S:0010` frame was drawn by
the thread itself, not by the hook, so **drawing from a foreign task does
work**, at least once. `S:0010` is the settle-wait stage, and it never
advanced.

### The `BXBX` scare, and why it was not the image

That flash was followed by a boot that printed

```
CPUfreq 400000 DRAMSize 1024
BXBXBXBXBXBX...          (477 pairs, then nothing)
```

i.e. it died *before* `BootManager V1.8` (which lives at flash `0x2D70` and is
never touched by our images). Three checks cleared the container:

* the chip was read back once the box was powered off: the dump was **byte
  identical** to `W25Q64FV_az_america_s926_USBREAD17.bin`
  (SHA-256 `67269164…7ad49`), so the write itself was perfect;
* the stage-1 verifier (`check_image`, entry `0x80003838`, parity routine
  `0x80003760`) was run under Unicorn on the real container and returned `0x1`
  (accept) for both stock and v17;
* the *same* image booted normally on the next power-up.

Conclusion: the `BXBX` loop was a socket/contact artefact of moving the chip by
hand, not a property of the container. The USB-update `E030` story does not
apply to direct SPI programming.

## 9.60  `0x8075F838` is **not** the system tick (v17's real bug)

v17 spent its settle wait polling a "tick" counter incremented by a hook at
`0x8075F838`. That address is not a timer. The whole function is:

```
8075f838  addiu $sp,$sp,-0x18
8075f83c  sltu  $3,$zero,$5
8075f840  ext   $6,$4,1,1
8075f844  and   $2,$6,$3
8075f848  sw    $ra,0x10($sp)
8075f84c  bnez  $2,0x8075f880
8075f850  move  $4,$5
8075f854  lui   $3,0x80a8
8075f858  move  $4,$zero
8075f85c  lw    $5,0x49d8($3)        # decrement a global counter
8075f860  addiu $2,$5,-1
8075f864  beqz  $2,0x8075f8a0
8075f868  nop
8075f86c  sw    $2,0x49d8($3)
8075f870  lw    $ra,0x10($sp)
8075f874  jr    $ra
8075f878  addiu $sp,$sp,0x18
```

It decrements the word at `0x80A849D8` and calls `0x8075F7C0` / `0x80760280`
on the two edge cases. It is a lock/counter helper on a hot path, not a
periodic timer. Hooking it also added a stack frame and four memory accesses to
something called from (probably) interrupt-sensitive code.

Consequence: the hook fired (or not), but the tick word never advanced, so
v17's wait `while (tick < 26000)` always fell through to its
`0x01C9C380` (30,000,000) iteration guard. At priority 28 that takes far longer
than the 20 s the box was given, the stage stayed `0x0010`, and the receiver
looked hung. **v17 never reached a single `fopen`.**

## 9.61  v18: the first FS call wedges the machine, silently

v18 removed the ISR hook and the tick wait, probed on the first pass, paced
later passes by *paint events* (the only clock we own), and made `H:` the last
`fopen` return so a blocking open would still be visible. Readout:

```
V:18 S:<stage> P:<path> Q:<entries> M:<open mask>
H:<last fopen rv> N:<last fread rv> D:<first data word>
R:<pass> T:<create tries> C:<paint counter>
```

Hardware result (2026-12-01):

```
V:18 S:0011 P:0000 Q:0001 M:0000 H:...
```

with the GUI frozen at `22:00` and the remote dead. `S:0011` is "starting a
probe pass" and `P:0000` is the first entry of the path list, `"/"`, so the
system died at or immediately after `fopen("/", "r")` — before any of the
`/udska1/...` candidates was tried.

### The UART says it is not a crash

A full capture of the failing boot (`/dev/ttyUSB1`, 115200 8N1) ends at:

```
>> Load code from SPI...
>> Check image parity...
>> Unzip Image Start....
>>  App Start...
[cyg_net_init] Init: mbinit(0x00000000)
...
GSHARDWARE : 5
M-ID = S926
C ID = 180     HW ID = 21     Sub Model ID = 1     R-Type = 37
Fpanel Type = 8
data len = 569502
logo 1 data len = 9685
logo 2 data len = 9685
bOK:1 180 180 21 21
```

No exception dump, no assert, no watchdog line — printing simply stops right
after app init. So the CPU is not taking a fault we can catch; the system is
**blocked** (a lock/semaphore that the UI thread also needs, or a scheduler
corruption), which is why nothing is printed.

### What v18 also proved

v17 froze the box *with no FS call at all*, while v19's bisect (below) is
designed to separate the three remaining candidates:

1. `0x8046BA38` called from the paint hook corrupts the scheduler;
2. `0x8064F0A8` (text renderer) called from a foreign thread deadlocks;
3. the FS call itself is the wedge.

Note that the visible band is written to a framebuffer that the *app* flips, so
after a freeze the screen shows the last frame the app managed to present —
readouts taken after a hang can lag the actual failing step by one flip.

## 9.62  Environment facts established in this round

* The OS really is eCos (`[cyg_net_init] Init: mbinit(...)`, `cyg_fileio`,
  `Cyg_Thread`): everything written earlier about eCos semantics applies.
* `0x809FFDAC == 1` (engine ready) and `0x80B8A86C != 0` (text struct) remain
  the correct gates; they gate exactly as before.
* The app's own USB path prefixes are a **pointer table**, not address xrefs:

  | location | value |
  |---|---|
  | `0x80A05824` | `0x8092A0A4` = `"/udska1/files"` |
  | `0x80A05828` | `0x8092A0B4` = `"/udska1/download"` |
  | `0x80A05838` | start of a 0x18-stride, 20-entry table (`index < 0x14`) |

  No `lui`/`addiu` pair in the whole image forms `0x8092A0A4` or `0x8092A0B4`,
  which is why the address-xref scanners report zero hits: these strings are
  only reachable through the table. The same caveat applies to most of the
  `/dev/usbmass%ld/%ld/0` family.
* Paths that the app itself builds for USB files are therefore
  `/udska1/files/<name>` and `/udska1/download/<name>`; `/udska1/<name>` is
  plausible but unconfirmed.
* Priorities are eCos-style (0 = highest). The clamp in `0x8046BA38` (minimum
  4) reserves 0–3 for system threads.

## 9.63  v19: one image that bisects create / draw / FS

Because two of the three suspects produce the same "GUI freezes at 22:00 with
no UART output", v19 (`F`-series bisect) answers all three in a single flash by
making the thread *stop at numbered stages* and letting the **paint hook** draw
the readout every 4th paint (the pattern proven by `s926_paintonly.s` /
`s926_drawlives8.s`). If the box dies, the last presented frame names the step.

Readout, band `(6,262)` 420x120:

```
V:19 S:<hook stage> T:<task stage> C:<paint counter>
H:<last fopen rv> N:<fread rv> D:<first data word>
```

The task walks:

| `T:` | meaning |
|---|---|
| `0001` | thread entered; waits 150 paints doing nothing |
| `0002` | about to call `0x8064F0A8` **from the task** |
| `0003` | text renderer returned |
| `0004` | still alive after the draw; waits 150 paints |
| `0005` | about to `fopen("/udska1/files/DOOM.WAD")` |
| `0006` | about to `fopen("/udska1/DOOM.WAD")` |
| `0007` | `fread` happened |
| `0008` | done, parked |

Interpretation: `T:0001` with `C:` rising = creation is safe; `T:0001` frozen =
creation kills it; `T:0002` frozen = the text renderer from a foreign task
deadlocks; `T:0005` frozen = the FS call is the wedge; `T:0008` with
`N:00000040 D:44415749` = the WAD was opened and read (`IWAD` little-endian).

Two changes were made along with it: stack raised from 8 KB to 16 KB, and the
control opens (`"/"`, `"/udska1/"`) dropped — a directory open is the most
likely reason v18 wedged on its very first path.

## 9.64  Toolchain landmine: a local `jal` in a linker-less payload is invalid

v19 originally called its own helpers with `jal wait_paints` / `jal do_read`.
Because the payload is assembled with `llvm-mc` and copied with
`llvm-objcopy` — **there is no linker to apply relocations** — a `jal` to a
local label assembles to `jal 0x00000360`, and the encoding jumps to
`0x80000360` at run time. That would have crashed into low RAM.

Every intra-payload call must therefore be register-based, as v17/v18 already
did for `draw_status`:

```
    addiu   $t9, $s0, wait_paints-base
    jalr    $t9
    nop
```

The build's jump check did **not** catch this: it derives both the expected and
the actual target from the same masked encoding, so a bogus target is
self-consistent. A real guard was added to `work/v19/build.py`:

```python
assert want >= 0x80400000, "%s at blob+0x%x targets %08x" % (kind, bloba, want)
```

`jal`/`j` inside the payload are now only allowed for real app addresses
(`0x80400000` and above). The payload's own labels are reached with
`addiu $t9,$s0,label-base` + `jalr $t9`, which also survives any future cave
move because every offset is computed from `base`.

## 9.65  Artefacts of this round

| file | size | SHA-256 |
|---|---|---|
| `AZ_S926_V2.35_usbread17.bin` | 4,988,984 | `ed1721d6…dfcdc4` |
| `W25Q64FV_az_america_s926_USBREAD17.bin` | 8,388,608 | `67269164…2b17ad49` |
| `AZ_S926_V2.35_usbread18.bin` | 4,988,984 | `b52add63…3eebca6aed2c` |
| `W25Q64FV_az_america_s926_USBREAD18.bin` | 8,388,608 | `59a50a03…5091307426` |
| `AZ_S926_V2.35_bisect19.bin` | 4,988,984 | `d8fffd5a…ae6228135cbfe4` |
| `W25Q64FV_az_america_s926_BISECT19.bin` | 8,388,608 | `d94e486c…bfbdda961725` |

Build/verify pipeline: `work/v18/build.py`, `work/v19/build.py` (both derive
from `work/v17/build.py`); sources `s926_usbread17.s`, `s926_usbread18.s`,
`s926_bisect19.s`. Each build asserts: payload fits `0x80A68000..0x80A693A4`,
cave is zero in the stock image, parity stored == computed, LZ round-trip
identical, and every differing word inside a hook or the cave. Since 9.64,
`work/v19/build.py` also asserts that every jump target is a real app address.
v19: k=24, payload 1843 B, stream 3,267,068 B
(356 B under the 3,267,424 limit), parity `0x7111f767`.

## 9.66  Where this leaves the port

The open question is no longer "can we run code" — we can, repeatedly, and we
can draw arbitrary text from a paint-hook *and* from a task of our own. The
question is **which context may legally perform file I/O**. v19 answers that
with one flash:

* if the wedge is the FS call, the VFS/fatfs route from a background task is
  dead and the next move is the raw block path —
  `scsi_read_write 0x80450740` with a pinned `scsi_link` (`0x80AE383C` /
  `0x80AE4740`) — scanning the stick's sectors for the `IWAD` magic
  (`0x44415749`) instead of resolving a name, then copying the 11,159,840-byte
  `DOOM.WAD` linearly (a freshly written file is almost certainly contiguous);
* if the wedge is the text renderer from a foreign task, all status must be
  drawn by the paint hook and the task must never touch the graphics library;
* if creation itself is the problem, the task must be created from a deferred
  context (e.g. a paint that is not nested inside the fill primitive), or the
  work must run in the paint hook in small slices across paints.

## 9.67  v19 on the box: create, foreign-task draw and fopen are all safe (2026-12-01)

`bisect19.txt` contains two frames grabbed by the user, before and after
pressing remote buttons several times:

```
V:19 S:00CC T:0001 C:00000010 H:00000000 N:00000000 D:00000000

V:19 S:00CC T:0008 C:000003C8 H:FFFFFFFF N:00000000 D:00000000
```

Read field by field:

| field | value | meaning |
|---|---|---|
| `S:00CC` | unchanged | `0x8046BA38` **succeeded**; the thread object was stored |
| `T:0001 -> 0008` | full walk | the task entered, drew, opened, read and parked; **nothing hung** |
| `C:0x10 -> 0x3C8` | +952 paints | the box stayed alive and kept repainting while buttons were pressed |
| `H:FFFFFFFF` | `-1` | the last `fopen` **ran and returned**; it did not block |
| `N:00000000` | 0 | no `fread` happened because no path opened |

So the three-way bisect is resolved, and all three suspects are cleared:

1. calling `0x8046BA38` (thread create) from the paint hook is safe;
2. calling the text renderer `0x8064F0A8` from a **foreign task** is safe;
3. calling `fopen` on a normal *file* path from that task is safe — a miss
   returns `-1` immediately, exactly like a normal libc.

The v18 freeze was therefore almost certainly the **directory open**
`fopen("/", "r")` (v18's path 0), which v19 dropped. A file open is not the
wedge. This also retroactively explains why v17 needed no FS call to freeze:
v17's own bug was the bogus `0x8075F838` tick wait (§9.60), a separate issue.

### What v19 did *not* answer

`H:FFFFFFFF` only says `/udska1/files/DOOM.WAD` and `/udska1/DOOM.WAD` were
not resolvable **at that moment**. Two mundane explanations remain, and they
are not distinguishable from a single frame:

* the stick was not inserted when the image was flashed and tested, or
* the app had not mounted it yet: the UI mounts `/udska1` when the USB menu is
  entered (`Initializing USB disk....`, `/dev/usbmass%ld/%ld/0`), not at boot.

Nothing in the payload is wrong in either case — the path simply did not exist
yet.

## 9.68  v20: a retrying path probe that survives plug-in after boot

v20 (`s926_usbprobe20.s`) keeps everything proven by v19 and changes only the
task's control flow: it **never parks on failure**. Each round it tries eight
candidate paths and, if none opens, waits 300 paint events and retries. Since
paint events are caused by remote input, pressing buttons makes it retry
faster. This means the stick can be plugged in and the USB menu opened
*after* the box has booted; the next round picks it up.

Readout (band `(6,262)` 420x120):

```
V:20 S:<hook stage> T:<task stage> C:<paint cnt> R:<attempts>
H:<last fopen rv> N:<last fread rv> M:<hit mask>
```

Task stages:

| `T:` | meaning |
|---|---|
| `0001` | thread entered, idle 150 paints |
| `0002` | about to draw from the task |
| `0003` | text renderer returned |
| `0004` | idle 150 paints after the draw |
| `0005` | probing the path table |
| `0007` | a path opened; `fread` 64 bytes, then `fclose` |
| `0008` | **FOUND** — parked, readout frozen with the result |
| `0009` | no path opened this round; wait 300 paints, retry |

Path table (mask bit `i` = `ptab[i]`):

| bit | path |
|---|---|
| 0 | `/udska1/DOOM.WAD` |
| 1 | `/udska1/files/DOOM.WAD` |
| 2 | `/udska1/download/DOOM.WAD` |
| 3 | `/udska0/DOOM.WAD` |
| 4 | `/udskb1/DOOM.WAD` |
| 5 | `/usb/DOOM.WAD` |
| 6 | `DOOM.WAD` (current directory) |
| 7 | `/udska1/DOOM.wad` |

The table stores **offsets** (`p0-base`), not absolute addresses: the payload is
copied to a runtime address with no linker, so at run time the task adds `$s0`
(the `base` symbol) to each entry. This is the data-section counterpart of the
`jalr $t9` rule in §9.64.

Success signature: `T:0008  N:00000040  M:<bit>` and `D` begins
`0x44415749` ("IWAD" little-endian).

### Build

Derived from `work/v19/build.py` (which already carries the
`want >= 0x80400000` jump guard). `work/v20/build.py`:

```
k=18  payload=1977  stream=3267032  margin=+392
parity stored 0x65d63f14 == computed
round-trip ok
app diff words 390, outside hooks/payload 0
jump targets ok: 8
```

## 9.69  Artefacts of the v19/v20 round

| file | size | SHA-256 |
|---|---|---|
| `AZ_S926_V2.35_bisect19.bin` | 4,988,984 | `d8fffd5a…ae6228135cbfe4` |
| `W25Q64FV_az_america_s926_BISECT19.bin` | 8,388,608 | `d94e486c…bfbdda961725` |
| `AZ_S926_V2.35_usbprobe20.bin` | 4,988,984 | `53dad747…18b3d4f` |
| `W25Q64FV_az_america_s926_USBPROBE20.bin` | 8,388,608 | `3d3cfed8…d58ab5` |

## 9.70  Next decision after v20

* `T:0008` with `N:00000040 D:44415749` -> path confirmed; the next build does
  the full 11,159,840-byte read into a RAM buffer (start with the app's own
  whole-file loader `0x806AB510(path,out)`, which mallocs, reads in 0x400-byte
  chunks and closes) and then the port proper.
* `T:0009` forever with `H:FFFFFFFF` even with the stick inserted and the USB
  menu opened -> `/udska1` is not where this firmware mounts the stick, and the
  raw block path is next: the device nodes are `/dev/usbmass0..3/N/0`
  (format `0x8091727C`), the eCos devtab entries are at `0x80A8F180..1FC`
  (name `/dev/usbmass3/` .. `/dev/usbmass0/`, handlers table `0x80A48860`),
  and the scsi read primitive is `0x80450740` (`scsi_link` globals
  `0x80AE383C` / `0x80AE4740`). That path reads sectors without any mount.
* `T:0005` or `T:0009` with a rising `R:` but a frozen `C:` -> the task is
  spinning while the UI stopped painting; press remote buttons to confirm the
  box is alive, then shorten the 300-paint wait.

## 9.71  v20 hardware result and its real bug: unaligned `ptab`

The v20 readout was reproduced twice and stopped at:

```
V:20 S:00CC T:0004 C:0138 R:0000 H:00000000 N:00000000 M:0000
```

`C:0138` (312) is exactly the end of the `T:0004` 150-paint wait, so the
sequence is: the paint at `C=312` showed `T:0004`; the task then ran (lower
priority than the display task), entered `retry`, incremented `R` to 1, set
`T:0005`, and died on the **first instruction of `try_loop`**. `R:0000` is on
screen only because no paint happened between the increment and the death.

That first instruction is:

```
addiu $t0, $s0, ptab-base
sll   $t1, $s2, 2
addu  $t1, $t1, $t0
lw    $t0, 0($t1)        <-- fault
```

In the first v20 build `ptab` landed at payload offset `0x719`, which is **not
word aligned**. MIPS32 `lw` requires a 4-byte-aligned address; an unaligned
load raises an Address Error exception, and on this box that is an instant
silent hang (no UART dump), exactly the observed behaviour. v19 never had this
because it used no path table.

Fix: `.align 2` before `ptab`, and hard assertions in the build for every
word-sized symbol (`ptab`, `attempts`, `buf`, and in v21 `want`/`drawn`/
`tstage`). The rebuilt aligned v20 has `ptab` at `0x72c`; v21 at `0x6fc`.

## 9.72  v21: self-identifying probe without paint-count waits

The frozen-frame lag makes a count-based probe unable to say *which* path
killed the box: the screen always shows the last frame that was presented, not
the step the task was on when it died. v21 replaces paint counting with a
render handshake:

* the task publishes `tstage = token` and `want = token`, then spins on
  `drawn == token`;
* the paint hook calls `draw_status` every 4th call; `draw_status` stores
  `want` into `drawn` **after** the fill and all three text calls have
  returned.

Because the task runs at priority 28 (below the display task), it cannot
observe `drawn == token` until the display task has yielded, i.e. after the
frame carrying the token has been presented. Before every risky call the token
is therefore already on screen:

| `T:` | meaning |
|---|---|
| `0001` | thread entered |
| `0100`..`0107` | about to `fopen(ptab[T-0x100])`; the path is on screen |
| `0007` | a path opened, `fread` 64 bytes in progress |
| `0008` | **FOUND**, parked, fd closed |
| `0009` | round finished with no hit; next round starts on the next paint |

Readout (band `(6,262)` 420x120), three lines:

```
V:21 S:<hook stage> T:<task stage> C:<hook calls> R:<rounds>
H:<last fopen rv> N:<last fread rv> M:<hit mask>
D:<first data word>          (44415749 = "IWAD")
```

There is no `wait_paints` call left in the payload. The old `T:0001`/`0002`/
`0003`/`0004` staging is gone: task-side drawing was only ever needed to prove
the renderer call was safe (v19), and the handshake now does the pacing.

Path table and mask bits are unchanged from §9.68.

### Build

```
k=21  payload=2012  stream=3266980  margin=+444
parity stored 0x51b5eaa1 == computed
round-trip ok
app diff words 379, outside hooks/payload 0
jump targets ok: 9
```

Artefacts:

| file | size | SHA-256 |
|---|---|---|
| `AZ_S926_V2.35_usbprobe21.bin` | 4,988,984 | `42e65be11bf5f82a0e75cdf3a3097dfa1d7cbc856114670a9ab94899ef79e3f9` |
| `W25Q64FV_az_america_s926_USBPROBE21.bin` | 8,388,608 | `4c507163a69abcd9681ed9ff3790b8e8c5fe94a852a9434eafd26c889ad4538a` |

### How to read the next run

* If the last frame is `T:010i` and the box is dead, path `i` is the culprit;
  the alignment class of bug is ruled out by the build assertions.
* If the box is alive and `T:` does not advance, press the remote once: the
  handshake only advances when the hook paints.
* `T:0008 N:00000040 M:<bit> D:44415749` means the WAD is reachable; the next
  build can do the full read.
* `T:0009` repeating with `H:FFFFFFFF` means no path opened; mount the stick
  (USB menu) and the next round will pick it up, or move to the raw
  `/dev/usbmassN/M/0` route in §9.70.

## 9.73  v21 hardware result: WAD found, path confirmed

The v21 image was flashed and run with the stick inserted and the USB menu
opened.  The readout settled at:

```
V:21 S:00CC T:0008 C:0034 R:0001
H:00000003 N:00000040 M:0040
D:44415749
```

(The on-screen `N`/`D` glyphs were transcribed as `:`/`0:` in the report of
the run; the values are the ones above.)

Interpretation, field by field:

| field | value | meaning |
|---|---|---|
| `T:0008` | found | the task took the success branch and parked |
| `H:00000003` | fd 3 | `fopen` returned a real descriptor, not `-1` |
| `N:00000040` | 64 | `fread` returned all 64 requested bytes |
| `M:0040` | bit 6 | path index 6 matched |
| `D:44415749` | `"IWAD"` | the first four bytes of a real WAD |
| `R:0001` | round 1 | it succeeded on the very first pass |
| `C:0034` | 52 | the handshake needed only ~13 hook draws |

Path index 6 is the **relative** entry:

```
p6: .asciiz "DOOM.WAD"
```

So the absolute candidates (`/udska1/DOOM.WAD`, `/udska1/files/...`,
`/udska1/download/...`, `/udska0/...`, `/udskb1/...`, `/usb/...`) all failed,
while the bare name succeeded.  This is a decisive result about the VFS:

* `/udska1` is **not** the directory the app exposes to `fopen` after the USB
  menu is entered; the pointer table at `0x80A05824`/`0x80A05828` is used for
  menu-internal path construction, not as a VFS root.
* The app changes its **current working directory** to the mounted USB
  directory when the USB menu is opened (or the USB filesystem is mounted over
  the cwd).  Relative names therefore resolve to the stick; absolute
  `/udska1/...` names do not.
* Consequence for the port: the loader must either run while the cwd is the
  USB directory (i.e. after the USB menu has been entered) or resolve the
  current directory first.  Using `DOOM.WAD` relative is the proven route.

This also explains why the v19/v20 absolute probes always returned `H:-1`
even with the stick present: the path was wrong, not the FS call.

The handshake behaved exactly as designed: the last frame names the step that
was reached, and the box survived all eight `fopen` attempts plus the
`fread`/`fclose` pair.  The unaligned-`ptab` class of fault is gone.

### What is now proven

1. A thread created from the paint hook can run the app's FS stack.
2. `fopen`/`fread`/`fclose` from that thread are safe, including a miss
   (`H:-1`) and a hit (`H:3`).
3. The USB WAD is reachable as relative `DOOM.WAD` once the USB menu has
   mounted the stick.
4. `D:44415749` confirms the first sector is a valid IWAD header.

The next build can drop the path bisect and go straight to the full read.

## 9.74  Memory map for the WAD buffer, and v22 (full read)

### The app's pools

The init routine at `0x803D4948` creates four zones through `0x46AD38` and then
hands the last one to `malloc`:

| call | size argument | name | handle/global |
|---|---|---|---|
| 1 | `0x03933333` (57.2 MB) | `VPool` | `0x80A9A134` |
| 2 | `0x00033333` (205 KB) | `PlatPool` | `0x80A9A128` |
| 3 | `0x00199999` (1.6 MB) | `APool` | `0x80A9A124` |
| 4 | `0x02C00000` (44.0 MB) | `AppPool` | `0x80A9A120` |

`0x804EC530` stores the AppPool handle into both `0x80A01760` and
`0x80A01764`. `0x804EC5B8` returns `*(0x80A01764)`, and `0x8051F0A8` is the
malloc wrapper:

```
0x8051F0A8(size)  -> 0x8046AF88(heap=*(0x80A01764), size, -1, &out)
0x8051F0E8(ptr)   -> free
```

So the general heap is **44 MB**, and an 11 MB allocation is about a quarter of
it. This is the buffer to use.

### The app's whole-file loader is not usable as-is

`0x806AB510(path, arg2)` does exactly the right first half:

1. `fopen(path, "r")` (mode string `0x8093A994` = `"r"`),
2. `0x8066B438(path)` for the size,
3. `malloc(size)`,
4. `fread(buf+off, 1, 0x400, fd)` until the whole file is read, with a small
   6-iteration settle loop after each chunk,
5. `fclose(fd)`.

But it then allocates a `0xAF0`-byte context and parses the file with a
format-specific routine, so it is not a generic "load into RAM" call. v22
reproduces only steps 1–5 and adds its own verification.

`0x8066B438(path)` itself opens the file with `0x80770538`, seeks to the end,
closes it, and returns the 64-bit size in `$v0`/`$v1` (0 on failure). It is the
app's own helper, used by the loader above.

### v22

Fixed path `DOOM.WAD`, no path table:

```
size = 0x8066B438("DOOM.WAD")
fd   = fopen("DOOM.WAD", "r")
buf  = malloc(size)
loop: fread(buf+off, 1, 0x400, fd) until off == size
fclose(fd)
xor  every 32-bit word of buf
```

Stages: `T:0201` size ok, `T:0202` fopen ok, `T:0203` malloc ok, `T:0204`
reading, `T:0205` read finished, `T:0008` loaded/verified, `T:0BAD` failed
(buffer freed, next round starts on the next paint).

Readout:

```
V:22 S:.... T:.... C:.... R:....
Z:<file size> P:<malloc pointer>
N:<bytes read> D:<first word> X:<xor of all words>
```

Expected for the stock `DOOM.WAD` (11,159,840 bytes, SHA-256
`ff2c301b…951902`):

```
Z:00AA4920  N:00AA4920  D:44415749  X:2C0FCF71
```

`X` is the XOR of every 32-bit little-endian word in file order, so it is
independent of the `fread` chunking.

### Build

```
k=24  payload=2149  stream=3267076  margin=+348
parity stored 0x5252f110 == computed
round-trip ok
app diff words 408, outside hooks/payload 0
jump targets ok: 13
```

Artefacts:

| file | size | SHA-256 |
|---|---|---|
| `AZ_S926_V2.35_wadload22.bin` | 4,988,984 | `ba79d38806fa5de99b671383a818bffda1d815ee1c286ad6fc228469e024cbf5` |
| `W25Q64FV_az_america_s926_WADLOAD22.bin` | 8,388,608 | `7816cdc0c82842e0327eb7fae7447521d88134ecf9322908996c21ff08423cb7` |

### How to read the v22 run

* `T:0204` frozen and the box alive -> the read is in progress (press once to
  see `N:` progress) or the USB stack is stalled.
* `T:0205` with `N` < `Z` -> short read; `X` will not match and the next round
  retries from zero.
* `T:0BAD` at boot is expected until the USB menu has been opened: the task
  starts before the cwd is the stick, the size query returns 0, and each
  remote press drives one retry.
* `T:0008` with `N:00AA4920 D:44415749 X:2C0FCF71` -> the full WAD is in RAM
  at the address shown in `P:`. That is the buffer the Doom engine must use.

## 9.75  v22 hardware result: the whole WAD is in RAM (2026-12-02)

The v22 image was flashed (verify OK) and run with the stick inserted. The
overlay read, transcribed exactly:

```
V:22 S:00CC T:0008 C:0240 R:0001
Z:00AA4920 P:86342510
N:00AA4920 D:44415749 X:2C0FCF71
```

Every field matches the host-side reference:

| field | value | meaning |
|---|---|---|
| `Z` | `00AA4920` | `0x8066B438("DOOM.WAD")` returned 11,159,840 |
| `P` | `86342510` | `malloc(0xAA4920)` returned `0x86342510` |
| `N` | `00AA4920` | every byte was read |
| `D` | `44415749` | first word is `IWAD` |
| `X` | `2C0FCF71` | XOR of all 2,789,960 words equals the file |

`R:0001` means the first attempt already saw the mounted stick, so the task
was created after the USB menu had set the cwd (or the first retry landed
after the mount). `C:0240` is the paint-hook counter at the moment of the
success frame.

### What this proves

* `malloc` from the AppPool can hand out an 11 MB block: the returned pointer
  `0x86342510` lies inside the 44 MB `AppPool`, and `0x86342510 + 0xAA4920 =
  0x86DE6E30` is still below the 128 MB DRAM top (`0x88000000`).
* The app's `fread` (`0x8066B2A8`) works from a foreign task for the whole
  file, in 0x400-byte chunks, with the relative path `DOOM.WAD`.
* The read is content-correct end to end, not just a byte count.

### The WAD contract for the port

The Doom engine must take its WAD from **`0x86342510`**, not from the file
system. The buffer is owned by our task and is not freed on success (the task
parks at `T:0008`). If a later build reloads the WAD, the address can differ;
the loader must publish it (as `P:` does here) and the engine must receive it
as an argument rather than hard-code it.

## 9.76  v23: the first Doom pixels (2026-12-02)

### What changed since 9.75

9.75 closed the game-data path: the whole `DOOM.WAD` (11,159,840 bytes) sits
in the AppPool and is content-correct.  The presentation path was also solved
while the report's §9.20–§9.54 were missing — the artefacts are still on disk
(`s926_fbprobe12/13.s`, `s926_fbping.s`, `s926_drawlives6–8.s`,
`s926_isrclock.s`, `fbout4–7.txt`, `drawlives_08.txt`):

| probe | result |
|---|---|
| FBPROBE12 (`fbout4.txt`) | surface +0x50 = `024002D0` (720×576), +0x60 = `A6EB73E0`, +0x70 = `A71E1440`/`A704C420` |
| FBPROBE13 | the three pointers are `0x195040` apart = 720×576×4 + 0x40: three 32bpp uncached buffers |
| DRAWLIVES6 | a 64×64 block at buffer offset `0x547E0` (row 120, x 120, pitch 2880) appears on the TV |
| DRAWLIVES7 | red at +0x5C appears ⇒ **+0x5C is the scanned plane** |
| DRAWLIVES8 (`drawlives_08.txt`) | `W:7`, ISR tick at `0x8075F838` counts (`T:000473EF` → `0004FCC9`) |

So §9.15/§9.17's "no CPU-writable framebuffer behind this surface" is void:
it was one read of +0x60 on one page.  The surface really has three 32bpp
buffers in physical RAM, the TV scans the one at +0x5C, and the interrupt tick
runs.  The port has both halves it needs: game data and a display target.

### v23 design

`work/v23/build.py` builds `s926_wadframe23.s` (payload 2,386 B, cave
`0x80A68800`, hook `0x8051F770`).  It keeps v22's proven load (size query,
fopen, malloc, fread, fclose, content check) and adds, in the same foreign
task, after `T:0008`:

1. **Header check**: `IWAD`, `numlumps = 0x892`, `infotableofs = 0xA9C000`,
   `infotableofs + 16*numlumps == size == 0xAA4920`.
2. **Lump lookup**: scan the directory for `PLAYPAL` (8-char NUL-padded name
   words `0x59414C50` / `0x004C4150`), publish `palptr = fbuf + filepos`
   and the XOR of its first 768 bytes.
3. **Paint**: from the fill hook (`0x8051F770`, the same hook as v22), on the
   first 8 calls after `T:0009` and every 16th afterwards, read surface +0x5C
   (guard: KSEG1 `0xA0000000..0xA8FFFFFF`, 4-aligned), and fill a 16×16 grid
   of 45×36 blocks — palette index `by*16+bx`, word `A<<24|R<<16|G<<8|B`
   (BGRA, proven by DRAWLIVES7's red `0xFFFF0000`), pitch 2880.
4. **Readout** (band 6,262 420×72, one line):
   `V:23 T:<stage> Z:<size> L:<numlumps> O:<infotab> K:<pal xor>`

`T:0009` = parsed and parked with the palette published; `T:0BAE` = the header
or directory was rejected.

### What to expect on the TV

* The whole screen shows Doom's 16×16 palette grid (the black/grey corner at
  the top-left, the reds in the third band).
* Readout: `V:23 T:0009 Z:00AA4920 L:00000892 O:00A9C000 K:54773F34`.
* No grid, readout still there → the +0x5C guard rejected the pointer, or the
  surface is not yet allocated when the hook runs.
* Grid with wrong colours → the format is ARGB/BGR rather than BGRA (flip the
  byte shifts).
* `T:0008` forever → the parse never finished (short read); `T:0BAE` → the
  header/directory check rejected the buffer.
* Nothing at all and no hang → the fill hook is not called on the page being
  viewed; open `Installation > Antenna Setting` (the hook is the rect-fill
  primitive, called by the page background).

### Offline verification (all passed)

* assemble: `llvm-mc -triple=mipsel -mcpu=mips32`; payload 2,386 B.
* container: stream 3,267,424 → **3,267,332** (92 B under the stock length),
  parity `0x3912C949` stored == computed, round-trip decode matches.
* app diff: 469 words, all at `0x8051F770` (hook) or inside
  `0x80A68800..0x80A69110`; cave beyond the payload still stock zeros.
* hook word `0x0829A200` = `j 0x80A68800`; stock prologue replayed.
* bootloader emulator (`work/emu.py`): `check_image -> 0x1` for both stock and
  patched containers.
* Unicorn, payload only:
  * parse: `ready 1`, `numl 0x892`, `infotab 0xA9C000`, `paloff 0xC`,
    `palptr 0x8300000C`, `palxor 0x54773F34`, parked in `sync_loop` at
    `T:0009` (the host reference matches);
  * grid: 414,720 words written, block origins/colours verified for indices
    0, 1, 2, 15, 16, 31, 128, 254, 255; the last pixel is at 1,658,876 of
    1,658,880, inside the buffer.

### Artefacts

| file | size | SHA-256 |
|---|---|---|
| `AZ_S926_V2.35_wadframe23.bin` | 4,988,984 | `e99709818e1d10d5e71c5fb505156269813d482424c5c709b40fd28ae0b452de` |
| `W25Q64FV_az_america_s926_WADFRAME23.bin` | 8,388,608 | `721f2bc3dc2bb7e41ef1f788683c8aec4f58970efc71e6e4b58edfbbec625e29` |

SPI image differs from stock only in `0x10014..0x3B0680`; the boot sector
(`0x0..0xFFFF`) and everything from `0x3D0000` are byte-identical.

### Note on the size limit

The "stream ≤ 3,267,424" rule is self-imposed (the stock length).  The actual
hard limit is the next region: container start at file `0x38`, next region at
file `0x3C0038`, so the stream could grow by ~129 KB before `build_image`
refuses.  v23 stays inside the conservative rule; a later build can spend that
headroom deliberately if needed.

### Risks

* +0x5C is the plane DRAWLIVES7 saw on the TV; if a different page re-points
  the surface, the guard falls back to nothing and only the readout shows.
* The grid is painted from the fill hook on selected calls, not every call: a
  page that repaints its background between two of our paints can erase it for
  up to 16 calls.
* The palette is painted into a buffer the display engine scans, so tearing is
  possible; it is a test pattern, not a renderer.

### Next

v24: `TITLEPIC` (lump 601, file pos `0x4BBB70`, 68,168 B, a 320×200 column
picture, header `320 200 0 0`) decoded through the palette and scaled 2.25× to
720×576 — the first real Doom art.  Then the E1M1 walk-through needs the
game loop on the `0x8075F838` tick and the sector renderer.

## 9.77  v23 on the box: the grid is on the TV (2026-12-02)

Flashed WADFRAME23.bin and took a photo.  Readout, exactly:

```
V:23 T:0009 Z:00AA4920 L:00000892 O:00A9C000 K:54773F34
```

The user's typed text shows `0:00A9C000`, i.e. the "O" glyph read as zero on
the photo; every field otherwise matches the expected line bit for bit.

Observation: coloured rectangles over the whole screen, image static.

Interpretation: this is a full pass.  `T:0009` says the parse finished,
`L` / `O` / `K` say the header, directory and palette were accepted, and —
the new part — the screen is covered with blocks, so the fill hook ran and
`paint_grid` wrote into surface +0x5C, the plane the display engine scans.
None of §9.76's failure branches apply (no "readout only", no `T:0008`,
no `T:0BAE`, no empty screen).  The frame being static is by design: v23
paints a fixed test pattern, it has no loop and nothing repaints it.

Reference frame: `work/preview_v23.py` renders the same buffer offline
(720×576, 256 blocks of 45×36, index `by*16+bx`, BGRA word
`A<<24|R<<16|G<<8|B`, pitch 2880) and writes `work/preview_v23.png`
(SHA-256 `ed41436f80d54c6191b28e3b4a171597be85a91f0fb65f2af20638e35974f78e`).
The script re-derives `paloff 0xC`, `palxor 0x54773F34` (match) and prints
the colours of 9 probe indices; the PNG's top-left corner is black/grey with
the red band visible, as on the TV.  So the painted bytes agree with the WAD
palette — no ARGB/BGRA flip, no wrong plane.

Doom is now visibly on the S926: game data in RAM, palette published, first
pixels on the scanned plane.  What remains is content: v24 draws a real lump
(`TITLEPIC`) instead of the palette grid, then the game loop on the
`0x8075F838` tick.

## 9.78  v24: TITLEPIC on the TV (2026-12-02)

### What changed since 9.77

9.77 confirmed v23 on hardware (palette grid + full readout).  v24 keeps v23's
load and parse byte for byte and replaces only the painting stage: it finds
`TITLEPIC` (lump 601) in the directory and decodes it through `PLAYPAL`
straight into surface +0x5C, full bleed 720×576.

### Surprise: this WAD's pictures use 4-byte post headers

The stock Doom picture format is a 3-byte post header
(`topdelta`, `length`, `unused`, then `length` pixels).  With that reading
`TITLEPIC` does not tile: every column of this lump is exactly **209 bytes**,
`320 * 209 + 1288 = 68,168` = the lump size, and the 3-byte parse runs off the
end of the lump within 14 columns.

Reading the same bytes with a **4-byte** post header tiles perfectly:

| check | result |
|---|---|
| posts per column | exactly 2, every one of the 320 columns |
| rows covered | 0..199 with no gap and no overlap, every column |
| column end | byte `0xFF` right after the second post, every column |
| offset table | `1288 + 209*sx`, perfectly monotone |
| rendered picture | the real Doom title screen (logo, marine, id logo) |

So `p += 4 + length`, pixels start at `p + 4`.  Everything below uses that.
`work/preview_titlepic.png` is the 320×200 decode; `work/preview_v24.png` is
the exact 720×576 frame the box should show, rendered from the emulated
surface buffer.

### v24 design

`work/v24/build.py` builds `s926_wadframe24.s` (payload 2,834 B, cave
`0x80A67724` — the *start* of the proven 7,296-byte zero run, so the payload
has room to grow without moving).  Hook is still `0x8051F770`.

* **find_tit**: same shape as v23's `PLAYPAL` scan (name words `0x4C544954` /
  `0x43495045`), then guards: `filepos != 0`, `filepos < size`,
  `size >= 1288`, `filepos + size <= size`, header word `0x00C80140`
  (320 | 200<<16) and left/top offsets 0.  Publishes `titptr`.
* **paint_titlepic**: walks each column's posts; for source pixel (sx,sy) it
  paints dest x in `[9*sx/4, 9*(sx+1)/4)` and dest y in
  `[72*sy/25, 72*(sy+1)/25)`.  Both are exact integer maps:
  `9*sx/4 = 2*sx + (sx>>2)` and `72*sy/25 = 2*sy + 22*sy/25` with the remainder
  carried forward (`r += 22; if r >= 25 { r -= 25; dy = 3 } else dy = 2`), so x
  is 2.25× and y is 2.88× — the 4:3 art fills the 4:3 surface.
* Every source pixel writes a fixed **3×3** block.  The extra row/column spills
  into the next source pixel's block and is repainted when that pixel is drawn
  (columns left to right, posts top to bottom); the last column's span is 3 wide
  and the last row ends at y=575, so nothing leaves 720×576.  That removed all
  the per-block branches.
* **No background pass**: TITLEPIC's two posts tile rows 0..199 in every
  column, so the 3×3 blocks cover all 414,720 pixels.  Dropping the black fill
  also removed 414,720 stores from every paint.
* Readout unchanged: `V:24 T:<stage> Z:<size> L:<numlumps> O:<infotab> K:<xor>`.

### The container budget (correction to 9.76/9.77)

The ~129 KB after the app container is **not** free space: it is the per-image
blob (256 B of high entropy) followed by 0xFF padding, and `build_image`
preserved it verbatim, so the container really was capped at the stock stream
length 3,267,424.  v24 needs 3,267,924 B on its own (the TITLEPIC decoder),
which is 500 over.

The blob's position is not fixed: v23's image already had it 92 bytes earlier
than stock (its stream was 92 B shorter) and the box booted it.  So
`s926fw.build_image` now lets a grown container consume the trailing 0xFF
padding: the blob stays immediately after the container and moves with it,
padding is re-emitted to the region end.  The build refuses this if the bytes it
would drop are not all 0xFF.  New stream 3,267,924, headroom 128,904.

### Verification

* **Painter (Unicorn, `work/v24/painttest.py`)**: `paint_titlepic` run on the
  real lump in a 720×576 buffer and compared word for word with a Python
  reference written from the picture spec: **414,720 / 414,720 words
  identical**, 405,636 painted, 9,084 black.  This proves the incremental
  x/y carries.
* **Search (Unicorn, `work/v24/parse_test.py`)**: entering at the `find_tit`
  setUp with the real directory, `titptr = fbuf + 0x4BBB70` as expected.
* **Container**: stream 3,267,924; parity `0x7ee24b2b` stored == computed;
  round-trip decode matches; 566 diff words, all at the hook or inside
  `0x80A67724..0x80A68136`; cave beyond the payload still zero; 11 jal and 5
  jalr targets check out.
* **Bootloader emulator**: `check_image -> 0x1` for both stock and patched
  containers.
* **SPI image**: boot sector (`0..0xFFFF`) and everything from `0x3D0000`
  byte-identical to stock; the 256-byte blob is present 500 B later than stock
  and byte-identical; the padding after it up to `0x3D0000` is all 0xFF.

### Artefacts

| file | size | SHA-256 |
|---|---|---|
| `AZ_S926_V2.35_wadframe24.bin` | 4,988,984 | `03362cadd42eccf1803e2157846867c4bd4008fd9f3fb3aba03c165a3ced13b3` |
| `W25Q64FV_az_america_s926_WADFRAME24.bin` | 8,388,608 | `7649a0afcd57dc2f09dcd95909f576e96b23239f8fe21e4e5d0c48888d135179` |
| `work/preview_v24.png` | 70,442 | `20c3fe1bc21c63f689f2ea515d176dcef59e84c2a35bf6263f63024aecf61499` |
| `work/preview_titlepic.png` | 46,351 | `f40e0d351565ae247d31a0f4cd3aad0f47c97bca43cd273d4b2b97b4ae7d7b7b` |

### What to expect on the TV

* The Doom title screen, full screen, 720×576 (the 320×200 art stretched to
  4:3 — the marine and the DOOM logo look slightly taller than the 320×200
  preview, which is correct for 4:3 pixels).
* Readout: `V:24 T:0009 Z:00AA4920 L:00000892 O:00A9C000 K:54773F34`.
* Still static: v24 paints a fixed picture on the first 8 hook calls and every
  16th afterwards; nothing animates yet.
* If the picture is missing but the readout is there, `T` is not `0009` (parse)
  or the +0x5C guard failed.  If the readout itself is missing, the hook was not
  called on the page being viewed.

### Risks

* The 3×3 overlap trick assumes a full-column picture (no transparent gaps).
  Doom 1.9 `TITLEPIC` qualifies; a picture with gaps would smear the pixel
  above/left of the gap.  A background pass should come back before decoding
  sprites/patches.
* The 4-byte post header is a property of this WAD's lumps; other picture
  lumps must be checked the same way before reuse.
* Moving the per-image blob by 500 bytes is new.  v23 already moved it 92 bytes
  and booted, but if v24 refuses to boot, reflash stock and check that blob
  assumption first.

### Next

The E1M1 walk-through: game loop on the `0x8075F838` tick (the ISR counter is
already proven), sector/wall rendering into the same +0x5C buffer, then input.

## 9.79  Dynamic loading over Ethernet: what the box already provides (2026-12-02)

### The question

Can the next payload be *sent over the network* instead of reflashed every
time?  The box has an RJ45 port and (per the owner) takes DHCP.

### Short answer

**Yes, with one final flash.**  The stock application already contains a
complete eCos/FreeBSD TCP/IP stack, a working Ethernet MAC + PHY driver and a
running TCP server.  Nothing in the networking layer has to be reversed: our
own payload can call the same `socket`/`bind`/`recvfrom` entry points the
vendor's own server uses.  That makes a **resident netloader** possible — a
small stub that is flashed once and thereafter accepts payloads over UDP.

The unavoidable part: the loader itself must live in the flashed image.
Nothing resident today accepts code; the vendor's server only answers a few
fixed `GET /` requests.  So v25 is a one-time flash; v26+ are network loads.

### Evidence in V2.35 (runtime addresses, `work/app.o` coordinates)

The boot log already showed the stack coming up before the UI:

```
[cyg_net_init] Init: mbinit(0x0) ... cyg_net_init_devs ... ifinit ...
Init device 'eth1'   [DRV_ETH / ETH_ISR / Network Delivery Thread]
PHY 0x3000 / iPhyAddress = 1 / Link Up ...
```

Strings in the image confirm the whole FreeBSD networking layer is linked in
(`zinit`, mbuf zones, `if_clone_create`, `SIOCGIFADDR`, `FIONBIO`,
`BOOTP/DHCP failed on eth0/eth1`, a DHCP/BOOTP client, `sendto error`,
`bind error`).  The interface is the on-board MAC (`DRV_ETH`, `eth0`), not only
the Ralink Wi-Fi driver.

The application itself runs a TCP server: `g_mscreen_server_task` /
`Http_Server_Thread`, which logs `listen port socket=%d tcplisten=%d`,
`Waiting client to connect`, `GET /%d HTTP/1.1` and
`Content-Type: application/octet-stream`.  Its bind call is a `sockaddr_in`
with `sin_port = 0x4E20`, i.e. **TCP port 20000**.

Disassembly of that server gave the stack entry points directly:

| function | address | notes |
|---|---|---|
| `socket` | `0x80772620` | eCos BSD wrapper, args `(domain, type, proto)` |
| `bind` | `0x807733D0` | `(fd, sockaddr*, len)` |
| `listen` | `0x80773520` | `(fd, backlog)` |
| `accept` | `0x80772AC0` | `(fd, addr, addrlen)` |
| `recvfrom` | `0x80772BD0` | `(fd, buf, len, flags, from, fromlen)` |

The vendor also ships thin app-level helpers that are easier to call than the
raw stack:

| helper | address | behaviour |
|---|---|---|
| `net_socket(kind)` | `0x805D43C8` | `0` -> UDP `socket(2,2,17)`, `1` -> TCP `socket(2,1,6)` |
| `net_bind_any(fd, port)` | `0x805D4458` | builds `sockaddr_in` (family 2, port in network order) and binds to `INADDR_ANY` |
| `net_close(fd)` | `0x805D4430` | closes through the app's fd table |
| `net_sendto(fd,buf,len,flags,ip,port)` | `0x805D4528` | sends `buf`; builds `sockaddr_in` from host-order `ip`/`port` |

**Correction (verified against the vendor call sites at `0x806A0350` and
`0x80738010`):** the two raw entry points are the other way round from an
earlier revision of this report. `0x805D4528` is the *send* helper (it builds
a destination `sockaddr_in`, then calls `0x80772BD0`). The raw pair is:

| raw call | address | 6th argument |
|---|---|---|
| `sendto(fd,buf,len,flags,to,tolen)` | `0x80772BD0` | `tolen` by **value** |
| `recvfrom(fd,buf,len,flags,from,&fromlen)` | `0x80772D50` | pointer; the callee dereferences it |

`0x80772D50` loads `*fromlen` (`lw $5,0($18)` in its datagram path), while
`0x80772BD0` stores the 6th argument straight into its `msghdr.msg_namelen`.
Calling `0x80772BD0` with a receive buffer therefore sends the buffer (usually
to a zero/garbage address) and returns `-1`; this is why v25/v26/v27 never saw
a datagram.

This is a normal BSD socket API in `kseg0`, so the linker-less payload can
`jal` it directly (all targets are above `0x80400000`, so the v19 build guard
accepts them).

### The design: v25 netloader, flashed once

The trick is to separate *loader* from *payload* and make the payload a
**function that returns**, not a body that takes over the hook:

```
paint hook -> netloader_tick:
   1. poll UDP port 20001, non-blocking (MSG_DONTWAIT)   ~ tens of us
   2. if a complete, CRC-checked image arrived:
        copy into a fixed exec buffer, synci (I/D cache), swap entry ptr
   3. if a payload is loaded:  jalr payload_entry(framecounter)
   4. else:                    draw the "waiting for net" readout
```

Consequences:

* **Hot reload, no reboot.**  A new payload takes effect on the next paint.
  The old payload is never overwritten while it is executing; the copy
  happens between frames.
* **No flash wear, no minipro clip, no power cycle** for normal iteration.
* The renderer (today 2,834 B in the cave) no longer has to fit the cave at
  all: it arrives over the wire.  Only the ~600 B loader stays resident.
* Same hook, same readout, same 720x576 surface — v24's painting code can be
  lifted into a payload almost unchanged; its entry becomes a subroutine.

Memory: the app's 44 MB `AppPool` (`malloc` wrapper `0x8051F0A8`) is available
for the staging buffer; execution can be a fixed region inside an existing
zero run (`0x80A77876`, 4,066 B or `0x80A85E50`, 4,488 B) so the entry address
is stable and the build's jump checks still work.

Protocol (deliberately dumb, ~120 lines of Python on the PC):

```
magic 'NPY1' | session u32 | seq u16 | total u16 | len u16 | crc32 u32 | data
```

* box binds UDP 20001, replies to the source address with an ACK per datagram
  (so the PC can retransmit);
* one datagram per payload chunk (<= 1200 B);
* CRC32 over the assembled image; only then copy + `synci`;
* on boot the loader broadcasts a 12-byte beacon so the PC finds the box
  without knowing the DHCP lease (or the IP is drawn on the OSD).

The loader can also expose the **USB fallback** with code already proven in
v21/v22: if no packet arrives within N frames, look for `PAYLOAD.BIN` with the
relative path (`fopen` from the hook's task works once the USB menu mounted
the stick, report 9.73).  Same CRC, same exec buffer.  That keeps the workflow
alive even when the box is off-network.

### Risks / open points

* **The interface must have an IP.**  The boot log prints
  `ip: 0x0 mask: 0x0 gateway: 0x0 dhcp: 0x0` — that is the app's *config
  record*, not necessarily the live interface.  With DHCP enabled in the
  menu the stack's own BOOTP/DHCP client runs; the first probe must confirm
  the lease by drawing the live address (ioctl `SIOCGIFADDR`, helper refs at
  `0x80776688`) or by answering a broadcast ping.
* **Context.**  The paint hook is the UI thread, not an ISR, but a blocking
  `recvfrom` would freeze the menu.  Only `MSG_DONTWAIT` (or `FIONBIO` via
  `0x80772EE0`) is acceptable; one poll per frame is cheap.
* **Cache coherency.**  Code written by `recvfrom` must be made visible with
  `synci` (MIPS32r2) before the first `jalr`; this is new territory for this
  project (all previous code came from flash).
* **A bad payload can hang the box** (it runs in the UI thread).  Recovery is
  a power cycle: the loader is in flash, so nothing has to be re-flashed.
* **One-time flash is unavoidable.**  No resident component today accepts
  code; the vendor HTTP server only serves fixed GETs.
* The hook only runs on the screen where v23/v24 painted.  Polling stops if
  the user navigates away; fine for development, not for a product.

### First step (read-only, one flash)

`v25` should do nothing but prove the path: bind UDP 20001 from the paint
hook, draw `V:25 I:<live ip> P:<port> N:<packets received>` and ACK any
datagram.  No jumping, no cache work.  If the readout shows a non-zero IP and
`N` increments when the PC sends a packet, the transport is proven and v26 can
add the CRC + hot-load.

A zero-risk check that needs *no* flash at all is available right now on the
v24 unit: with DHCP enabled, `curl http://<box-ip>:20000/` should hit the
vendor's `g_mscreen` HTTP server.  If that answers, the stack and the lease are
already good, and the only remaining question is our own socket code.

### Budget

Current v24 stream is 3,267,924 B of a 3,396,828 B limit, i.e. **128,904 B of
headroom** — far more than a 600–800 B loader plus its readout strings.  The
loader therefore does not need a new cave layout; it can sit at the current
cave base and leave the payload regions free.

## 9.80  v25: the UDP probe on the box (2026-12-02)

### The curl result

```
$ curl -v http://192.168.1.51:20000/
* Established connection to 192.168.1.51 port 20000
> GET / HTTP/1.1
* Empty reply from server
```

An empty reply is the expected answer: that server only understands
`GET /<program index>` and closes on anything else.  What matters is the first
line — **TCP connect completed**.  So the Ethernet MAC, the eCos stack, the
DHCP lease (192.168.1.51) and the inbound path all work on the v24 unit.  That
removes the biggest unknown from 9.79.

### v25 design

`v25` does one thing: use the same socket API ourselves.  Source
`s926_netprobe25.s`, built by `work/v25/build.py`.

* the paint hook (same site as v23/v24) creates a 16 KB, priority-28 task once;
* the task calls `net_socket(0)` (`0x805D43C8`, UDP `AF_INET/SOCK_DGRAM`),
  then `net_bind_any(fd, 20001)` (`0x805D4458`), then blocks in
  `recvfrom` (`0x80772BD0`);
* each datagram increments a counter and publishes the sender's IPv4 address
  and the first 4 data bytes (both byte-swapped so the OSD reads in natural
  order);
* the hook draws them every 4th paint:

```
V:25 T:0003 N:00000000 S:00000000 D:00000000      <- waiting
V:25 T:0005 N:00000005 S:C0A80101 D:4E505931      <- 5 packets from 192.168.1.1
```

Stages: `T:0001` task entered, `T:0002` socket created, `T:0003` bound and
waiting, `T:0005` at least one datagram, `T:0BAD` socket/bind failed (retries
after a short delay).

The task never touches graphics; the hook never blocks.  The socket call
arguments follow the raw BSD entries exactly: `recvfrom` is `0x80772D50` with
`from` at `16($sp)` and `&fromlen` at `20($sp)` (the callee dereferences that
slot), while `sendto` is `0x80772BD0` with the destination pointer at
`16($sp)` and the length by value at `20($sp)`.  The vendor send helper
`0x805D4528` wraps the latter and takes host-order `ip`/`port` values.

**Note:** the v25 readout quoted below was produced before this ABI was
disentangled and cannot be reproduced with the code as described; treat the
v27 telemetry as the first trustworthy receive evidence.

### Offline verification

* `work/v25/tasktest.py` (Unicorn, stubs for the three app calls) runs
  `thread_entry` with one fake datagram from 192.168.1.1 carrying
  `"NPY1 probe 1"`.  Observed calls: `sock=1 bind=1 recv=2`;
  published words `tstage=00000005 count=00000001 ip=C0A80101
  dw=4E505931`; `$gp` restored.  **task test: ok**.
* build: payload 1,323 B, stream 3,267,156 B (margin **+129,672**), parity
  `0xdd7596cf` stored == computed, LZ round-trip identical, 273 diff words,
  none outside hook/payload, 8 jump targets verified, both `jalr` labels
  resolved.
* image: boot sector `0..0xFFFF` and `0x3D0000+` byte-identical to stock;
  every diff inside the app container (`0x10016..0x3B0683`, before the next
  region at `0x3C0038`); padding to `0x3D0000` all `0xFF`.

### Artefacts

| file | size | SHA-256 |
|---|---|---|
| `AZ_S926_V2.35_netprobe25.bin` | 4,988,984 | `9cc0935c0a918ee102ec596e0b1affcd5a7e70df2fb04fc270633aa5e43589f3` |
| `W25Q64FV_az_america_s926_NETPROBE25.bin` | 8,388,608 | `a409e3fa70502c1127c06465252bcae9b3e4fa95e9fb0865b37b66664c9966b6` |

Client: `work/v25/send.py` (defaults to 192.168.1.51:20001, five packets).

### How to run

1. Flash stock, then `W25Q64FV_az_america_s926_NETPROBE25.bin`.
2. Open the screen where v23/v24 painted (the hook only runs there) and leave
   it up.  The band shows `V:25 T:0003 N:00000000 ...`.
3. `python3 work/v25/send.py`.
4. Expected: `T:0005`, `N` rising per packet, `S:C0A80101`, `D:4E505931`.

If `N` stays 0 while `T:0003` is shown, the socket is bound but no datagram is
reaching it (IP/route/VLAN or the sender's target address).  If `T:0BAD`
appears, the socket or bind failed — the task retries every second, so the
readout will flicker between `0BAD` and `3`.

### Next

With the transport proven, v26 turns the probe into the loader: add CRC,
staging buffer, `synci`, and the tick ABI from 9.79, then start moving the
TITLEPIC renderer into a network-delivered payload.

## 9.81  v25 on hardware: T:0003 / N:0 is the sender's fault, not the box's

First hardware readout of v25 (flashed stock then `NETPROBE25`):

```
V:25 T:0003 N:00000000 S:00000000 D:00000000
```

`T:0003` is the *good* resting state: the task got through `net_socket(0)` and
`net_bind_any(fd, 20001)` and is parked inside `recvfrom`.  `N:0` therefore
means no datagram was delivered to the bound socket, and the sender side was
checked first.

### What the PC was doing

```
$ ip -4 addr show enp70s0
2: enp70s0: <BROADCAST,MULTICAST> ... state DOWN
       inet 192.168.1.1/24 scope global enp70s0
$ ip route get 192.168.1.51
192.168.1.51 via 192.168.0.1 dev wlan0 src 192.168.0.6 uid 1000
```

The wired NIC is administratively down, so it has no `192.168.1.0/24` route and
the kernel sent every probe out of Wi-Fi toward the 192.168.0.1 router.  `send.py`
printed `sent N` anyway — UDP `sendto` to a routable-but-wrong path succeeds
silently, which is exactly the trap that hid the problem.  (The earlier
`curl http://192.168.1.51:20000/` test worked because the link was up then.)

Bringing the link up needs root: `sudo ip link set enp70s0 up`, until then
`sudo -n`/plain `ip` returns `Operation not permitted`.

### Fix in the client

`work/v25/send.py` now pins the socket with `SO_BINDTODEVICE` (option 25,
default `enp70s0`, override with `--dev`) and turns a send failure into a hard
error:

```
$ python3 work/v25/send.py 192.168.1.51 3
sending to 192.168.1.51:20001 via enp70s0
send 1 failed: [Errno 101] Network is unreachable
hint: is the cable plugged in and the link up?
      sudo ip link set enp70s0 up ; ip -4 addr show enp70s0
```

No reflash is needed for this: the box is already in the correct state.

### Readout reference (unchanged)

| readout | meaning |
|---|---|
| `T:0003 N:0` | bound and waiting — packets are not arriving |
| `T:0005 N:n` | `n` datagrams received; `S:`/`D:` decode the last one |
| `T:0BAD` flicker | socket or bind failed; retries every ~1 s |

### Next

If `N` still stays at 0 with the wired link genuinely up and the box answering
(`ping 192.168.1.51`, `curl -v http://192.168.1.51:20000/`), the remaining
unknown is the box's *current* lease, which the v25 readout cannot show: the
next probe (v25b) should publish the box's own IP (via `SIOCGIFADDR` on
`eth1`) so the PC address never has to be guessed again.

## 9.82 v25b: isolate why recvfrom never returns

- Port 20001 is genuinely open on the box: 3 sends to :20001 produce 0
  ICMP port-unreachable, while 3 sends to :8526 produce 3.  So the stack
  queues datagrams to our socket; the thread's recvfrom path is the problem.
- v25b changes the recvfrom call to the proven internal recv() path
  (from=NULL, fromlen=0) used by 0x80772d30, and adds two diagnostics:
  I: recvfrom iteration count, R: last return value.  Stage meanings now:
  T:0003 bound & waiting in recvfrom; T:0004 recvfrom returned <=0 (see R:);
  T:0005 datagram received.
- Also publishes count/dw as before (ip stays 0 in this variant).
- Build: work/v25b/build.py -> AZ_S926_V2.35_netprobe25b.bin /
  W25Q64FV_az_america_s926_NETPROBE25b.bin (payload 1431 B, stream 3,267,128,
  margin +129,700, parity 0x6a1825e1, round-trip ok).
- Interpretation of the next readout:
  * T:0005 ... -> delivery works; the v25 bug was the from/fromlen args.
  * T:0004 R:FFFFFFFF -> recvfrom returns -1 immediately (bad argument).
  * T:0003 I:00000000 -> recvfrom blocks forever or the thread died;
    next step is a non-blocking variant.

## 9.83 v27: receive actually works (ABI disentangled, 2026-12-02)

The v25/v26/v27 failure was an argument-order error, not a firmware limit.
The two raw BSD entries are:

| call | address | 6th argument |
|---|---|---|
| `sendto(fd,buf,len,flags,to,tolen)` | `0x80772BD0` | length by **value** |
| `recvfrom(fd,buf,len,flags,from,&fromlen)` | `0x80772D50` | **pointer**, callee does `lw $5,0(ptr)` |

`0x805D4528(fd,buf,len,flags,ip,port)` is the vendor *send* helper: it builds
a `sockaddr_in` from host-order IP/port after a writability `select`, then
calls `0x80772BD0`.  Earlier notes had recv and send swapped, so v25-v27 were
sending a 32-byte stack buffer to a zero address and never reading a datagram.

Fixed v27 receives on `0x80772D50` with a real `socklen_t` (`sa_len = 32`
before every call) and reports telemetry through `0x805D4528` to
`192.168.1.1:20002`.  Hardware evidence after flashing:

```
TLM ver=27 stage=5(datagram) count=0 rv=0x00000018 err=0x0
    raw0=b'NPY1' raw1=b'\x00\x00\x00\x00' niter=1 chunk=8
```

`rv=0x18` is the 24-byte control datagram, `raw0='NPY1'` is the magic read
from the receive buffer: the box really read what the host sent.  A 24-byte
probe then advanced `rcvd` 0/3 -> 1/3 -> 2/3 before completion, so chunk
delivery and session tracking work.

## 9.84 The completion hang: 16-bit mask on a 32-bit heap address

After the third chunk the whole box froze.  The completion path ran CRC32 and
then a cache flush; the flush aligned its start with

```
andi    $t1, $a0, 0xffe0
```

`andi` takes a 16-bit immediate, so for a heap buffer at `0x80C00000` the
result was `0x00000000`.  `cache`/`synci` on that unmapped user address raised
an exception in kernel mode and the CPU stuck in the exception path, which is
why even the network stack and `ping` died.  It was not an unsupported
`SYNCI`: the instruction was fine, the address was 0.

The fix uses the full 32-bit mask and walks lines with portable MIPS32r1
cache ops:

```
lui     $t1, 0xffff
ori     $t1, $t1, 0xffe0
and     $t1, $a0, $t1
...
cache   0x15, 0($t1)        # D: writeback + invalidate
cache   0x10, 0($t1)        # I: invalidate
addiu   $t1, $t1, 32
...
sync
```

The D writeback is required: the stores landed in the write-back D-cache, and
without it the instruction fetch could read stale RAM.

Completion now also emits stage markers 7 (verifying CRC), 8 (flushing) and 9
(flushed) before stage 6 (loaded), so another hang can be localised from
telemetry alone.

### Offline proof before reflashing

`work/v27/tasktest.py` loads one session and checks reassembly, CRC, stage 6
and the telemetry frame.  `work/v27/hooktest.py` goes further: it feeds the
real `probe.bin` in 8-byte chunks, then enters the paint hook's `call_payload`
with `s0=base`, `s5=0x2A` and checks that the payload ran, wrote
`probe=0xA500002A`, returned, cleared `state`, and reached the hook tail jump
`0x8051F780`.  Both pass without `-O` (assertions enabled).

## 9.85  v27 hardware hang: two concrete bugs found in the *27.s sources (2026-12-03)

The build reproduced the documented hashes byte-for-byte, `probe.bin` matched
the blob, and both offline tests (`tasktest.py`, `hooktest.py`) passed — so the
hang is not a build mismatch.  Reading the sources against the disassembly
found two defects; one is a guaranteed UI freeze, the other is a cache flush
that uses a mechanism the SoC was never shown to honour.

### 9.85.1  `s926_testpay27.s`: it *receives* instead of sending

The payload comments say "opens a UDP socket once and sends `N2TL27OK`", and
the code then does:

```
jal 0x80772d50          # this is recvfrom
```

§9.79 and the ABI table in §9.83 settle the pair: `0x80772D50` is
`recvfrom(fd, buf, len, flags, from, &fromlen)` and blocks until a datagram
arrives; `0x80772BD0` is `sendto` with the 6th argument by **value**.

Consequence on the box: the loader calls the payload from the paint hook
(`call_payload`), so the first paint after the payload is loaded enters a
blocking `recvfrom` on UDP 20003 **inside the UI thread**.  The picture stops
updating and the box looks hung.  The loader task itself keeps running (that
is why a telemetry query may still be answered from a frozen-looking box).

Fix: build the sockaddr, pass its pointer at `0x10(sp)`, the length `16` by
value at `0x14(sp)`, call `0x80772BD0`, and gate it with a `done` word so it
sends once per load instead of on every paint.  Socket failure also sets
`done`, so a missing network never retries forever in the paint path.

Assemble it the same way as the probe (no build script exists):

```
llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_testpay27.s -o /tmp/tp.o
llvm-objcopy -O binary --only-section=.text /tmp/tp.o /tmp/tp.bin
```

### 9.85.2  `flush_fn` used "hit" cache ops, not the sequence this CPU is proven on

v27 flushed the freshly received payload with `cache 0x15` / `cache 0x10`
(the *hit* writeback-invalidate / invalidate ops).  The box froze again with
that build.  The stale-`andi` bug is fixed, so the remaining suspicion is the
op class itself.

The stage-1 bootloader does this operation **on every boot** on this exact
CPU: it decompresses the app into `0x802B0000` and must make it fetchable.
Its routine (stage1.dis `0x54D8` and `0x5530`) is:

```
54d8: lui   $3, 0x8000
54dc: ori   $4, $3, 0x3fff
54e0: cache 0x1, 0x0($3)      # D: index writeback + invalidate
54e4: addiu $3, $3, 0x20
54e8: sltu  $2, $4, $3
54ec: beqz  $2, 0x54e0
...
5538: cache 0x0, 0x0($3)      # I: index invalidate
553c: addiu $3, $3, 0x20
```

i.e. **two passes, `cache 0x1` then `cache 0x0`, 32 bytes per step**, no
`sync` between them.  That is now what `flush_fn` does, with full 32-bit
masks (an `andi 0xffe0` truncates `0x80C00000` to 0; the old comment in
§9.84 blamed `SYNCI` for the freeze, but `synci` was never the problem —
any cache op on address 0 was).

The generated routine (`llvm-objdump` of `/tmp/v27/p.o`):

```
9ac <flush_fn>:  beqz  $5, 0xa00        ; size 0 -> done
9bc:             and   $11, $4, $9       ; mask 0xffffffe0, full 32 bits
9c0:             addu  $8, $4, $5
9c4:             addiu $8, $8, 0x1f
9c8:             and   $8, $8, $9        ; end aligned up
9cc <fl_d_loop>: sltu  $10, $11, $8
9d8:             cache 0x1, 0($11)       ; D pass
9e0:             addiu $11, $11, 0x20
9e4 <fl_i_reset>: and  $11, $4, $9
9e8 <fl_i_loop>: sltu  $10, $11, $8
9f4:             cache 0x0, 0($11)       ; I pass
9fc:             addiu $11, $11, 0x20
a00 <fl_done>:   sync; jr $ra
```

### 9.85.3  Rebuilt artefacts

```
k=0 payload=3508 stream=3267952 margin=+128876
source parity stored d12fe8eb computed d12fe8eb
app diff words 691, outside hooks/payload 0
jump targets ok 16, jalr local targets ok 5
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_netloader27.bin` | 4,988,984 | `31492bc23ca2ae1acb0db7fd65474c80bc0b03d4a891a1c84c3145bc595db92b` |
| `W25Q64FV_az_america_s926_NETLOADER27.bin` | 8,388,608 | `dcd8deddb8f3e7189cfd1a4b410c2d16aefe439e2a48800861110d588646f5af` |

`probe` moved with the new flush code: `blob+0xCD0` = **`0x80A683F4`**, so
`work/v27/probe.bin` was regenerated (24 B, SHA-256
`c92f301999a51e2ffb618ee80ccab47ed210ef92a546268cec4bfce4577d522a`).
Re-run `work/v27/buildprobe.py` after *every* loader rebuild.

Offline re-verification after the change: `tasktest.py` still reports
`T:6, count=1, loaded=1, entry=0x00C00000`, `rcvd=1/1`, and a valid `NLR1`
frame; `hooktest.py` still ends with `probe=A500002A`, `state=0`, and the
hook tail jump to `0x8051F780`.  Neither models the cache ops (they are
NOP'd out), so the hardware behaviour of the flush is *not* covered by them.

### 9.85.4  What to run, and how to read the result

1. Flash `W25Q64FV_az_america_s926_NETLOADER27.bin` (check parity first:
   `python3 s926fw.py parity` on the `.bin`).
2. Power up, open a text page, then `python3 work/v27/send.py --ping`.
   Expected: `T:3 (bound/waiting)`, `N` rising.
3. `python3 work/v27/send.py work/v27/probe.bin`.
   Expected: stages 7 -> 8 -> 9 -> 6, `L:1`, and `probe=0xA5xxxxxx` in the
   telemetry (the frame counter is the low 16 bits).

Reading the outcome:

* `T:6 L:1 probe=0xA5...` -> the loader works; the previous hang was one of
  the two defects above.  Continue to the Doom payload.
* `T:7`/`T:8` then quiet and the box still answers `--ping` -> the freeze is
  inside `flush_fn`; the next build must flush a *copy placed in the cave* or
  call the bootloader's own routine instead.
* `T:6 L:1` but `probe=0` -> the payload did not run (or it ran from a
  non-executable heap page); the next build copies the payload into the cave
  and executes it there.
* no telemetry at all and the UI frozen -> the hang is before the task runs;
  `--ping` from a second terminal distinguishes "loader task dead" from
  "UI only".

## 9.86  Hardware result (2026-12-03): the rebuilt v27 no longer hangs — payload loaded

Readout after flashing the 2026-12-03 `NETLOADER27` image and sending
`work/v27/probe.bin`:

```
V:27 T:0005 N:0000000E S:C0A80101 D:4E505931
I:0000000F R:00000018 L:1
```

| field | value | meaning |
|---|---|---|
| `T:0005` | datagram received | **not** the final stage: the last packets were retransmissions that arrived after completion, and the stage is set before the duplicate check |
| `L:1` | loaded | the completion path ran: CRC32 verified and `flush_fn` returned; the `cache 0x1`/`0x0` two-pass sequence did **not** hang the CPU |
| `N:0x0E` | 14 valid `NPY1` packets | several sender rounds of the 3 chunks plus control packets |
| `I:0x0F` | 15 `recvfrom` calls | the task is alive and looping |
| `R:0x18` | last `recvfrom` = 24 | the last datagram was a 24-byte control/query packet |
| `S:C0A80101` | 192.168.1.1 | the peer address is being decoded correctly |
| `D:4E505931` | `"NPY1"` | the magic is read from the receive buffer in the right byte order |

So both fixes are confirmed on hardware:

* the UI does not freeze at completion, i.e. the bootloader-style index-op
  flush (`cache 0x1` then `cache 0x0`, 32-byte steps) is the correct
  mechanism for this SoC, and `synci`/hit-ops were red herrings;
* `staging` was reassembled, CRC-checked, flushed, `entry` set, and the box
  stayed alive (the OSD kept repainting with `T`/`N`/`R` updating).

`T:0005` instead of `T:0006` is expected, not a regression: `send.py` keeps
sending rounds until it sees `loaded`, so at least one more chunk of the same
session lands *after* the completion path.  `pkt_normal` sets `tstage = 5`
before the duplicate check, so the final displayed stage falls back to
`datagram`.  `L:1` is the authoritative "load finished" bit.

What this does **not** yet prove: that the payload executed.  The probe
heartbeat is only in the 60-byte `NLR1` telemetry (`+0x38`), not in the OSD
band.  The next step is therefore a query, not another flash:

```
python3 work/v27/send.py --ping
```

Expected line: `probe=0xA5XXXXXX`, with `XXXX` the low 16 bits of the paint
hook's frame counter (`$s5`).  If `probe=00000000`, the flush/load path is
proven but the `jalr` into the heap payload is not; then the next build must
copy the payload into the code cave and execute it there.

## 9.87  v27 second fix: execute the payload from the cave, not the heap (2026-12-03)

### What the hardware answered

The query after the successful load came back (full log in the terminal run of
`python3 work/v27/send.py work/v27/probe.bin`):

```
TLM ver=27 stage=7(verifying crc) ... rcvd=3/3 loaded=0 probe=00000000
TLM ver=27 stage=8(flushing caches) ... loaded=0 probe=00000000
TLM ver=27 stage=9(flushed)          ... loaded=0 probe=00000000
TLM ver=27 stage=6(loaded)           ... loaded=1 probe=00000000
loaded: 24 bytes on the box
```

So the receive/CRC/flush/entry path is confirmed end to end (`rcvd=3/3`,
`L:1`) but `probe` never changed.  The probe payload itself is correct: its
object has **no relocations**, and its `lui 0x80a7` + `sw -0x7b38($10)` really
computes `0x80A683F4` (the loader's probe word).  Therefore the image either
never reached the payload or the `jalr` into the malloc'd staging buffer
faulted.

### Change: fixed executable buffer inside the cave

The cave is proven executable — the loader itself runs from it every frame —
and it is written at runtime (all telemetry state lives there).  The payload
now lands in a fixed buffer there:

```asm
line2:
    .space  32
    .align  5
payload:                 # blob+0xEA0 = 0x80A685C4, 3200 bytes
    .space  3200
```

Completion path (stage 7 CRC pass, then):

1. `sltiu psz, 3201` — reject a payload that cannot fit (stage `0x0BAE`,
   `probe = 0x0BAD0000|psz` (top 16 bits `0BAD`) with the size) and drop the session;
2. byte-copy `staging -> payload`;
3. stage 8 marker, then `flush_fn(payload, psz)` (same bootloader-style
   `cache 0x1`/`0x0` sweep, now over a 32-byte-aligned cave address);
4. stage 9 marker; `entry = payload`; free the heap staging buffer;
5. `probe = entry` so telemetry shows the jump address before the first paint;
6. `loaded = 1`, stage 6 marker.

`call_payload` in the paint hook now writes a **liveness marker** before the
`jalr`:

```asm
    andi    $t0, $s5, 0xffff
    lui     $t3, 0xdd00
    or      $t0, $t0, $t3
    addiu   $t4, $s0, probe-base
    sw      $t0, 0($t4)
    move    $a0, $s5
    jalr    $t1
```

so one telemetry read distinguishes the three outcomes:

| `probe` | meaning |
|---|---|
| `0xA5XXXXXX` | payload ran from the cave (XXXX = paint frame counter) |
| `0xDDXXXXXX` | the hook reached the call, the payload did not write |
| `0x80A685C4` | no paint has entered `call_payload` since the load |
| `0x0BADxxxx` | payload larger than the 3200-byte exec buffer (`xxxx` = size, top 16 bits `0BAD`) |

### Rebuilt artefacts (2026-12-03, second build)

```
k=0 payload=6944 stream=3268188 margin=+128640
source parity stored d12fe8eb computed d12fe8eb
app diff words 735, outside hooks/payload 0
jump targets ok 17, jalr local targets ok 5
parity stored 3259ba14 computed 3259ba14, round-trip ok
_start blob+0x000 -> 0x80a67724     payload blob+0xea0 -> 0x80a685c4
probe  blob+0xda4 -> 0x80a684c8
```

| artefact | size | SHA-256 |
|----------|------|---------|
| `AZ_S926_V2.35_netloader27.bin` | 4,988,984 | `e8ac2cab6623cc8e80767aa09f0f4b38054cacb4ad97d365a6a52a8ca165423f` |
| `W25Q64FV_az_america_s926_NETLOADER27.bin` | 8,388,608 | `829451f9a58ed9bb9fae76e6cc477fffbbdea539ee4392e63127fde8cb30dbfc` |
| `work/v27/probe.bin` | 24 | `1152ece691feb0a0eb8e7e1d21200fa6ab3a0caa15819f274fc427ab1a8fe679` |

Cave usage: blob is 0x1B20 of the 0x1C80 cave, so 0x160 (352 B) remain for
future loader growth.  The 3200-byte exec buffer is the current ceiling for a
payload; the v24 renderer was 2,834 B, so the next renderer step fits, but
larger payloads need either a bigger zero run or a working heap-exec path.

`work/v27/buildprobe.py` was re-run after the rebuild (probe word moved from
`0x80A683F4` to `0x80A684C8`).

### Offline verification

* `work/v27/tasktest.py` now also asserts `entry == CAVE + payload`
  (`0x80A685C4`), that the copied bytes equal the received image, that the heap
  staging buffer was freed (`free == 1`), and that the telemetry `probe` field
  reports the jump address: **passes**, `T:6 count=1 loaded=1 rcvd=1/1`.
* `work/v27/hooktest.py` feeds the real `probe.bin`, then enters
  `call_payload`: **passes**, `entry=0x80A685C4`, `probe=0xA500002A`,
  `state=0`, stops at the hook tail `0x8051F780`.

Neither test models the `cache` ops (they are NOP'd), so the hardware flush
behaviour remains hardware-only evidence.

### What to run

1. Flash `W25Q64FV_az_america_s926_NETLOADER27.bin` (check
   `python3 s926fw.py parity` first).
2. `python3 work/v27/send.py work/v27/probe.bin` — expect stages 7 -> 8 -> 9
   -> 6, `L:1`, then the probe line.
3. Read `probe=` from the run or a following `--ping`:
   * `probe=0xA5xxxxxx` -> payload execution is proven; go on to the renderer.
   * `probe=0xDDxxxxxx` -> the hook called it and the cave copy still did not
     run; the next suspect is instruction fetch from the cave page (flush or
     page mapping), not the network path.
   * `probe=0x80A685C4` -> no paint entered `call_payload` after the load; the
     OSD was not repainting, so the payload dispatch must move to the loader
     task.
   * `probe=0x0BADxxxx` -> payload too large for the 3200-byte buffer.

## 9.88  Hardware result (2026-12-03): cave-exec build loads, probe polled too early

### The run

`python3 work/v27/send.py work/v27/probe.bin` against the cave-exec image
(`829451f9...`), payload `probe.bin` (`1152ece6...`, 24 B):

```
TLM ver=27 stage=7(verifying crc)     count=5 rcvd=3/3 loaded=0 probe=00000000
TLM ver=27 stage=8(flushing caches)   count=5 rcvd=3/3 loaded=0 probe=00000000
TLM ver=27 stage=9(flushed)           count=5 rcvd=3/3 loaded=0 probe=00000000
TLM ver=27 stage=6(loaded)            count=5 rcvd=3/3 loaded=1 probe=80A685C4
loaded: 24 bytes on the box
probe=80A685C4 (payload executed)
```

The whole receive side is now clean and reproducible: a single sender round
(3 chunks of 8) is enough, `rcvd=3/3`, CRC passes, both cache passes return,
`L:1`.  There is no hang and no reset; subsequent datagrams keep the loader
looping (`stage=5`, `niter` climbing).

`probe=80A685C4` is exactly the value the completion path itself stores
(`probe = entry`, step 5 in 9.87), i.e. the cave exec buffer's address.  It is
the word at the moment of the **first** query, which `send.py` sends less than
a second after the load completes - before the next paint pass can dispatch the
payload.  So this line is *not* the `0xDD`/`0xA5` verdict; it only says the
load-time marker is still in place.

The old tool text was wrong here: it printed `(payload executed)` for any
non-zero probe, which includes the entry address.  `send.py` now classifies the
word (`describe_probe()`): `0xA5......` executed, `0xDD......` hook reached the
call but the payload did not run, `0x0BADxxxx` (top 16 bits `0BAD`, then the
size) payload too big, anything else (the `0x80A685C4` entry value) "no paint
has dispatched it yet".  It also polls
up to 8 times (~3 s) instead of 4 before giving up, so a paint pass gets a
chance to rewrite the word.

### The OSD band read after the run

```
V:27 T:0005 N:00000008 S:C0A80101 D:4E505931
I:00000009 R:00000018 L:1
```

`N:8` valid packets and `I:9` receive iterations are both **post-load** values
(the load completed at `count=5`, `niter=5`), and `L:1` is on the band.  The
band is painted only by `draw_status`, which is only reached from the paint
hook's `gated_draw` - the block immediately after `call_payload`'s `jalr`.
So the paint hook *has* run after the load and has taken the dispatch path
(`entry` was non-zero, so it wrote the `0xDD` marker and called the cave copy).
The probe word therefore changed after the poll above; the only question is
whether the payload body then overwrote it with `0xA5`.

Consequence: this build is a clear improvement on the first v27 (which froze
in `flush_fn`) and on the heap-exec build (`probe` stayed `0` forever).  Both
loop-free execution and post-load paint dispatch are now evidenced; payload
execution still needs one read of the probe word *after* a paint.

### Next step (one command, no flash)

```
python3 work/v27/send.py --ping     # with the box left running
```

* `probe=0xA5XXXXXX` (now reported as "payload executed, frame N") - the
  cave exec path works; the network-loaded payload milestone is closed.  Go to
  v28: bigger receive buffer/chunk and the Doom E1M1 renderer payload
  (v24 renderer was 2,834 B, fits the 3200-byte buffer).
* `probe=0xDDXXXXXX` - the hook dispatches, the cave copy still does not run;
  next suspects are instruction fetch/flush over the cave page, not the
  network (try flushing the whole blob range, or executing a 4-instruction
  stub written by the loader itself).
* `probe=0x80A685C4` still, on a repeat - the band was stale and the hook is
  not dispatching after all; move payload dispatch into the loader task.
* `probe=0x0BADxxxx` (top 16 bits `0BAD`, then the size) - payload over
  3200 B; send a smaller image.

## 9.89  Main-menu Doom launcher investigation (2026-12-03)

The goal is a persistent **Doom** option below **USB Control** in the receiver's
main menu, which should start the already working USB Doom loader. No menu or
firmware patch has been made yet.

### Safe runtime observations

* `work/v27/menu_pointer_probe28.s` reads only the known global at
  `0x80A05724`. On the open main menu it reported `A9000000`, so this global
  UI context pointer is null there and is not the root-menu object. The earlier
  probe that also dereferenced `+0x11CC` did not complete; do not use that
  object offset through this global.
* `work/v27/key_probe28.s` reads (without consuming) the panel queue at
  `0x80AC281C`; the sample after navigation was `A65400FF` (head 5, class 4,
  value `00FF`). This ring was unchanged by the tested Up/Down actions, so it
  is not the IR key path for these remote presses.
* `work/v27/ir_probe28.s` reads the separate last-IR word at `0x809F9DAC`.
  Hardware samples were `A740D02F` after Up and `A740708F` after Down. Static
  code at `0x80402E28` stores that value, then `0x80402E60` and related code
  process it.
* `work/v27/menu_caller_probe28.s` reads the resident hook's saved caller
  address at `0x3C($sp)` and publishes it as `A9xxxxxx`. It returned
  `A962FC28` after a menu repaint, identifying the rectangle-fill helper path.
  The follow-up probes `menu_parent_probe28.s` and `menu_outer_probe28.s`
  returned `A95409B8` and `A9540AD0` on different repaint paths. These are
  return sites in the generic menu-item painter at
  `0x805408B8`, at its callers around `0x805409B0` and `0x80540AC8`.
  Disassembly shows the painter is iterated by `0x80540A10`; that iterator is
  called from the menu controller at `0x80546740` (`jal` at `0x80546798`)
  and from another state path at `0x805468D8`. The outer probe's nominal
  `0x100($sp)` sample overlaps this same call chain rather than exposing the
  controller's caller, so use a newly verified stack offset before treating it
  as a deeper frame.
* Static cross-references show `0x8055EBD8` is the owning event/UI routine;
  it is called from `0x8051B374`, and calls the menu controller at
  `0x80546740` on its event-`0x12` branch (`0x8055F61C`). The controller builds
  a local list widget, runs the remote-input loop through `0x8062AC90`, and
  commits its action value to `0x80A05054` on the confirm path. The safe global
  read probe returned `A9000001` after Up. The list navigation helpers at
  `0x80541008`/`0x805410A0` write small change/direction codes to that global,
  so it is not the focused-row index.

The callbacks run only after the relevant paint hook fires; a loaded payload
may continue to show `probe=0x80A85E60` until a menu action causes a repaint.

### Probe failure / recovery

The read-only candidate selection probe `work/v27/menu_focus_probe28.bin`
attempted to recover the widget pointer from `0x74($sp)` and read its
`+0x28` field. The receiver stopped answering telemetry after this probe was
loaded and a repaint was requested. The stack-derived pointer mapping was
therefore not validated and may be invalid; do not resend this probe or
dereference that candidate. A subsequent v28 ping timed out. Recover the box
with a power cycle before any further network diagnostics.

### What the string tables establish

The localized resource table beginning at `0x80A09ED4` contains the generic
labels `Installation`, `Channel Manager`, `System Setting`, `Parental Control`,
`Timer Adjust`, `Antenna Setting`, and other built-in labels. The separate
USB-resource tables beginning at `0x80A0A878`, `0x80A0D28C`, and related
language copies have `USB Control` at index 0 and `USB Menu` at index 1.
These are language lookup tables, not the main-menu item/action list. Changing
one of these label pointers alone would not add a working launcher.

### Next reverse-engineering target

The root menu is now identified in the static image. Its constructor at
`0x80540BB0` sets the list size to five (four on a conditional firmware
path), assigns `0x80540AF0` as the row label callback, and reads the
title “Main Menu” from the active language table at offset `0x384`.
The callback jump table at `0x808F4858` maps rows 0–4 to Installation,
Channel Manager, System Setting, USB Control, and Additional Function.
USB Control is zero-based row 3 and uses language offset `0x9A4`.
The active language table pointer is initialized at `0x8059DC80`.

On confirm (event `0x19`), the controller at `0x80546870` reads the
selected row from `0x38($sp)`, corresponding to widget offset `0x28`.
The common dispatch call is at `0x805468B0` and targets `0x80546698`.
Inserting Doom after USB Control requires updating the label callback,
list size and dispatch together, preserving Additional Function on the
five-row path. Check row geometry before changing the count.

Continue from `0x8055EBD8` and `0x80546740` to identify the root-menu item
source and action dispatch for USB Control. Avoid more stack-derived pointer
reads until the callback frame mapping is independently validated. The
receiver recovered after power cycling; a fresh v28 ping returned stage 5,
`loaded=0`, `probe=0`, so the unsafe runtime probe is no longer resident.
handler, then add one list item and one action that starts the USB Doom loader
after the receiver has mounted the USB filesystem. The current network payload
hook is not itself a persistent menu-registration mechanism.

## USB keyboard investigation

The v2.35 application contains a generic HID driver. The string
`uhidev` at `0x80916294` is passed to the registration routine
`0x80443908` by `0x804532F0`, together with a driver descriptor at
`0x809FFABC`. Code at `0x80453328` references `hiddev` and calls
`0x80459948` with `0x00010004` (Generic Desktop / Joystick usage).
This suggests a joystick-specific consumer and does not establish a
keyboard consumer. No `ukbd` symbol string was found in the raw image.
The stock menu did not respond to the user's keyboard.

Trace the registered HID driver's attach and interrupt callbacks to
identify where a Keyboard usage (`0x00010006`) can be observed. Confirm
an actual report on hardware before designing DoomGeneric key mapping.

The driver table points to `0x80452C2C` for matching,
`0x80452CA8` for attach, and `0x8045316C` for the probable detach
callback. The matcher returns priority 2 for interface class 3 (HID),
without requiring a joystick usage. The attach path at `0x80453048`
iterates report IDs and checks for input, output, and feature reports.
It tries to bind a child through `0x80443F64`; only a successful bind
stores the child in the per-report table at offset `0x40` of the parent
state. The generic HID registration routine is referenced indirectly by
the entry at `0x809FF53C`. This points to a keyboard child driver as the
place to extend support, pending confirmation of the interrupt callback
and the child's open/close contract.

The joystick attach callback at `0x804533A4` initializes its HID child
state with the parent pointer at `+0x04`, report ID at `+0x08`, and
report callback `0x80453844` at `+0x10`. That callback treats its first
argument as child state and its second as report data. The descriptor
getter at `0x80453234` returns the parent descriptor pointer and length
from offsets `+0x34` and `+0x38`. Joystick detach at `0x80453764`
calls `0x80453248` when the child's open flag at `+0x09` is set.
That close path decrements a shared parent count at `+0x44` and
releases resources only for the final open child. The corresponding
open routine and report length argument still need confirmation.

The HID parent already enumerates the endpoints needed for a keyboard.
At `0x80452D44` it gets each interface endpoint descriptor through
`0x80446270`. It checks the IN direction and interrupt transfer type,
stores the endpoint address at parent `+0x10`, and reads its maximum
packet size from descriptor bytes 4 and 5. Parent `+0x08` holds the
interface handle. These fields provide a route to a keyboard reader
even if the generic HID open entry cannot be recovered.

The USB stack's transfer primitives are visible in an existing bulk
caller near `0x80453E68`: open pipe `0x80445894`, allocate transfer
`0x80445F54`, configure transfer `0x804458BC`, and submit
`0x80445BCC`. That example establishes the shared transfer setup,
not periodic interrupt polling. The transfer setup stores the callback
at transfer `+0x24` and clears `+0x14` before submission. Trace
completion and resubmission before using these primitives in a keyboard
probe. The joystick report consumer remains identified, but the
generic HID open entry and report dispatch length are unconfirmed.

The USB hub setup at `0x80444518` uses the same interrupt pipe
constructor as the notification endpoint at `0x80454C80`. The
constructor at `0x804460C4` takes the interface, endpoint address,
buffer, length, completion callback, callback context, polling
interval, transfer flags, and output pipe pointer in that order.
It allocates one transfer and stores it at pipe offset `0x24`.
The notification setup then enables the pipe through `0x80445E94`,
which marks and submits that transfer. Existing completion callbacks
receive the transfer, private context, and USB status in the first
three arguments. The transfer status getter near `0x80446208`
reads the completed byte count from transfer offset `0x14`
and transfer status from `+0x20`. Both interrupt examples call
`0x80446BE4` on an error path.

Hardware confirmed R5 via `[USBProbeR5Init:245]` and `:262`.
A flash drive triggers HDMI “USB Ready” but neither the drive nor the
keyboard produces the R5 enumeration marker at the hub call site
`0x80445008`. This rules out that site as a confirmed observation point
for this receiver's physical port. It does not establish that the
keyboard failed enumeration.

The “USB Ready” renderer is `0x805B9600`, with event `0x102` selecting
language table offset `0x9B8` on the branch at `0x805B963C`.
Use that event as a positive control, then trace the storage event
producer toward the active host path. The new-device routine
`0x80447F04` also has a separate stock caller at `0x80446DC0`,
which R5 does not instrument.

R6 was confirmed on hardware by `[USBProbeR6Init:245]`. The flash
drive and keyboard produced no R6 trace. The application event receive
wrapper at `0x8051CBD0` copies the four queue words to its callers.
The event consumer at `0x8062B158` handles raw event `0x102` before
the UI call sites patched in R6. It can suppress the event or translate
it to `0x00800004` or `0x00800006`. A raw event trace belongs before
that branch, rather than at the R6 notification sites. This is a
storage control point. Keyboard detection still requires a trace
upstream of storage class filtering.

### Resume with the existing R7 image

The last supplied UART capture showed R6. The repository already has an
8 MiB direct SPI image, `W25Q64FV_az_america_s926_KEYBOARD_PROBE_R7.bin`.
The R7 patch instruments the raw event receive call at `0x8062ACF8`,
both known new-device call sites, and the generic HID attach path.
Several trace messages still carry earlier revision numbers. Use
`USBProbeR7Init` in the boot log to identify the image.

Capture UART from boot with the USB ports empty. After startup, insert a
known working flash drive and wait for HDMI “USB Ready.” Look for the
raw event line, especially event `00000102`, and any enumeration lines.
Remove the drive and connect the keyboard to the same port. Record any
enumeration and HID attach lines before and after a key press.

A raw event from the flash drive validates the application event hook.
An enumeration line from the drive validates the upstream hook for that
port. Keyboard enumeration without a HID attach narrows the investigation
to configuration and interface matching. HID attach moves it to opening
the interrupt pipe and observing reports. If the drive shows HDMI “USB
Ready” without either trace, the observation points still need validation.

### R8 HDMI readout

R8 displays `USB R8 P:00 E:0000 S:0000` and
`H:0000 R:0000 Q:0000`. The hexadecimal fields show the last
enumeration port, enumeration calls, storage notifications, HID attach
calls, successful eight-byte reports, and last raw event of at least
`0x100`, respectively. The hooks keep these values in RAM. The stock
OSD paint path draws the band when its renderer is ready. Open a menu
to trigger a repaint if the band disappears with the channel banner.

Compare the baseline with a flash drive after “USB Ready,” then remove
it and connect the keyboard to the same port. Record the counters
after connection and after pressing and releasing a key.

### R9 keyboard attach and transfer diagnostics

In `probe_r8.txt`, the flash drive produced `E:0003 S:0001 H:0000
R:0000`. After switching to the keyboard, the counters read `E:0004
S:0002 H:0001 R:0000`. That confirms entry into the HID attach hook
with the keyboard connected. The storage counter includes removal.

R9 retains `E`, `S`, `H`, and `R` and adds these hexadecimal fields.

| Field | Meaning |
|---|---|
| A | Stock HID attach return value, low byte |
| I | Interface class, subclass, and protocol |
| EP | Matched interrupt endpoint address and packet size, low byte of each |
| O | Open interrupt pipe return value, low byte |
| N | Enable interrupt pipe return value, low byte |
| C | Completion callback count, including errors and short reports |
| X | Last completion status and actual length, low byte of each |

An all-F result is the initial value before the step is recorded.
Cold boot with the keyboard disconnected, open a menu to see the
baseline, then connect the keyboard and capture the overlay again after
pressing and releasing a key. For a standard boot keyboard, expect
`I:030101`. The current probe requires an eight-byte interrupt endpoint.

### R10 active configuration

The R9 hardware result was `A:00 I:030102 EP:FFFF O:FF N:FF
C:0000 X:FFFF R:0000`. The attached interface declares boot mouse
protocol. The probe's boot keyboard filter therefore stopped before
opening a pipe.

R10 uses the stock interface lookup at `0x804462BC` on the USB device
pointer retained by HID attach. The HDMI overlay shows the total active
interface count and up to eight rows. Each row gives the USB interface
number, class/subclass/protocol, and the first interrupt IN endpoint
address and low byte of its maximum packet size. `IN:0000` means no
matching endpoint was found. R10 inventories the active interfaces
without opening pipes on sibling interfaces. The existing attach and
transfer results remain on the first three lines.

### NETLOADER28 baseline after the R10 hang

R10 hung on USB insertion. After restoring NETLOADER28, the user received
v28 telemetry with the keyboard attached. The ping confirms the network
task is alive. It supplies no HID device handle or interface information.

The stock enumeration routine stores a device pointer in a bus address
table at `bus + 0x34 + 4 * address` (`0x804480F0–0x8044810C`).
The interface lookup at `0x804462BC` expects that device pointer, reads
the active configuration at device offset `0x54`, and indexes interface
records of size `0x20` through device offset `0x3C`. A network snapshot
still needs a confirmed root for the active bus. Do not reuse a handle
from the R10 image or assume the controller's runtime object is at a
fixed address.

A host descriptor dump from the same keyboard can independently answer
whether it advertises a boot keyboard interface as well as a boot mouse
interface. It cannot establish which interfaces the S926 configured.

The host dump identifies the Genius wireless receiver as `0458:6001`.
Its active configuration exposes the following interfaces at full speed.

| Interface | Class/subclass/protocol | Interrupt IN | Maximum packet | Interval |
|---|---|---|---|---|
| 0 | 03/01/02 | 82 | 64 bytes | 10 ms |
| 1 | 03/01/01 | 83 | 64 bytes | 10 ms |
| 2 | 03/01/01 | 81 | 64 bytes | 10 ms |

R9's eight-byte endpoint requirement rules out both keyboard endpoints
even if their attach path is reached. A follow-up must separate the
64-byte endpoint maximum from the actual report length. The host dump
does not include report descriptor bytes. Linux exposes those bytes as
`report_descriptor` in each corresponding HID device directory under
`/sys/bus/hid/devices`. Its resolved path identifies the USB interface.

The Linux descriptor capture in `out_usb` identifies interface 2
(`1-2:1.2`, endpoint `0x81`) as the ordinary keyboard. It has a
Generic Desktop Keyboard collection and no report ID. Its input
report is eight bytes in report protocol: modifier bits, one
reserved byte, and six HID keyboard usage slots. Its output report
contains five LED bits and three padding bits. Interface 1 carries
system controls (ID 6), consumer controls (ID 3), and vendor reports
(IDs 5 and 2). Interface 0 is the mouse (ID 1).

For the Genius receiver, focus report capture on interface 2. Size
the interrupt buffer for the endpoint maximum of 64 bytes and use
the actual transfer length when decoding. The descriptor describes
an eight-byte input report without switching protocols. Linux's
capture identifies the report layout but does not establish that
the S926 attached interface 2 or received reports from it.

R11 removes the R10 sibling interface walk. The HDMI field `IF` is
a bitmask of interface numbers observed in successful HID attaches.
`01` means interface 0 was seen. Bit `04` marks interface 2.
R11 attempts an interrupt transfer only on interface 2 with protocol
`03/01/01`, endpoint `0x81`, and a 64-byte maximum packet size.
It leaves the current protocol in place and records completed
eight-byte reports. `LAST KEY` shows the last nonzero usage from
the first key slot. This is a direct SPI diagnostic image.

R11 hardware readings before and after insertion changed from
`E:0002 H:0000 IF:00` to `E:0003 H:0001 IF:01 A:00 I:030102`.
Only the mouse reached HID attach. R12 wraps the stock matcher pointer
at `0x809FFABC` and returns the original match priority unchanged.
The new line shows total matcher calls (`M`), offered interface
bits (`OF`), positive match bits (`OK`), and the low byte of the
most recent enumeration return (`ER`). The existing `IF` mask
still identifies successful attaches. In these masks, bit `04`
identifies the keyboard interface.

The R12 capture in `probe_r12.txt` shows successful enumeration
and `OF:07 OK:01 IF:01` after insertion. All three interfaces reach
the HID matcher. Only interface 0 matches and attaches. R13 adds the
most recent sample per interface with the attach argument word at
`+0x30` (`F`), descriptor class/subclass/protocol (`D`), and the low
byte of the stock match priority (`P`). All-F fields indicate no
sample yet. The branch at `0x80452C44` returns zero for nonzero
`F` before the class check. R13 observes that decision without
changing it.

R13 hardware reported `F:875F6B58 P:00` in the last sample for each
interface, alongside `OK:01 IF:01`. Interface 0 had a positive match
earlier. R14 retains the first eight matcher samples that have interface
descriptors and shows them in call order. The sequence starts at boot
and no newer sample overwrites an earlier one. Boot with the USB ports
empty and insert only the Genius receiver to keep the trace focused.

R14 showed interface 0 matching with zero context and priority 2.
The next three samples (interfaces 0, 1, and 2) shared context
`875F6B18` and had priority zero. The stock HID attach writes
`sp + 0x10` into shared attach arguments `+0x30` at `0x804530D0`
in the delay slot of the child attach call. It clears that word at
`0x80453108` on success. The failure branch at `0x804530D8` skips
the clear, and final child disposal at `0x80453124` does not clear it.
This accounts for a stack pointer surviving into the sibling match
calls. R15 saves the incoming word and restores it when stock HID
attach returns. It preserves the marker during the nested search and
the original decision logic in all matcher calls.

R15 hardware confirmed all three HID attaches (`OK:07 IF:07`).
The keyboard pipe opened (`EP:8140 O:00`), but enable returned
`N:12` before any completion. The submitter follows the transfer's
`+0x0C` pointer to a buffer descriptor and checks its first three
words at `0x80445C98–0x80445CC8`. R16 provides a persistent descriptor
with a linear data pointer and zero alternate and segment pointers,
matching the stock interrupt notification call. The receive buffer
remains 64 bytes.

The separate R16 and NETLOADER28 images both use the stock paint hook
at `0x8051F770` and overlapping diagnostic space starting near
`0x80A67724`. To retrieve these values with `send.py`, a combined
image needs a shared paint path and nonoverlapping layout. A fixed
USB counters record could then be read by the network status handler.

R16 hardware enabled the interrupt pipe and received three successful
eight-byte reports (`N:00 C:0003 X:0008 R:0003`). Usage `04` confirmed
the A key. R17 compares key membership across consecutive valid reports
and tracks modifiers separately. An unchanged report does not generate
another transition. Error usages 1 through 3 preserve the prior state.
Detach emits releases for held keys. The HDMI line shows counts
`DN` and `UP`, plus `EV` with bit `0x100` set on press and the HID
usage in the low byte. This build observes transitions before wiring
them into Doom's input path.

## Doom display timing

The working 640×400 build reported about 18 FPS. The 320×200 copy
reported 21.7–22.2 FPS. The profiling build at 640×400 showed
5–6 ms for the framebuffer copy, 37–49 ms for the firmware commit,
and 9–11 ms elsewhere. Skipping the stock commit only displayed an
initial screen on hardware.

The internal timing firmware wraps the stock surface lock call at
`0x8046FE74` and the display submission call at `0x8047001C`.
The matching ELF reports the last call's elapsed time as `L` and
`S`, using the same CP0 clock conversion as the FPS overlay. A
zero reading may mean the call site was skipped or elapsed time
was below 1 ms. `P` remains the mean time for the entire commit.
The counters cover those two call sites on the selected commit
path. Other branches and work are included only in `P`.

The first hardware timing run showed `P` at 37–39 ms and `S` at 0.
The second timing image also measures the alternate call at
`0x8046FF24` to `0x8046F5A0`. That path can call into the
display driver before the original measured call is reached.
Both submission wrappers publish to the same `S` word, so the
same timing ELF can be used with either firmware image.

R2 hardware showed `P` at 38–40 ms and both `L` and `S` at 0.
R3 moves the probes to the separate branch reached from `0x8046FE6C`.
The existing ELF now displays time inside the call at `0x80470060`
as `L` (display preparation), and time inside the call at
`0x80470088` as `S` (display driver update). These meanings apply
to R3 only. The frame still goes through the stock commit.

R3 hardware isolated the delay. Copy `C` was 5–6 ms, full commit
`P` was 38–40 ms, and other work `O` was 9–11 ms per frame.
Preparation `L` was 38–40 ms and driver update `S` was 0.
The matching `L` and `P` readings place nearly all observed commit
time in `0x8046F6C8`. The zero for `S` can mean a skipped call or
less than 1 ms of work. The next profiling points are the calls
at `0x8046F858` and `0x8046F9A8`, which enter graphics routines
`0x803E69D8` and `0x803E66A8`. Timing those routines and their waits
would distinguish a fixed synchronization delay from work that
scales with the number of pixels. The direct scanout experiment
showed only an initial screen, so retain the stock commit while
measuring. The 320×200 build remains the measured speed improvement.
