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
