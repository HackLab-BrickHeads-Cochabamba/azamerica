# Build Doom for the S926

This port runs DoomGeneric as a static MIPS32 little-endian ELF under the
receiver's stock v2.35 firmware. The menu launches the ELF from USB. The
engine uses the firmware's display, USB storage, and input services.

## Prerequisites

- A Linux host with Bash, Python 3, Make, Clang, LLVM tools (`llvm-mc`,
  `llvm-nm`, `llvm-objcopy`), and Wine for the firmware compressor.
- A MIPS little-endian GCC toolchain. The package used in this project
  was Bootlin `mips32el--glibc--stable-2024.05-1`. Use the cross
  compiler itself for `CC`, without extra arguments.
- A DoomGeneric checkout. The known source revision is
  `e257a09527062bfb986b6e5e0780839b6cbd5b71`.
  [DoomGeneric upstream](https://github.com/ozkl/doomgeneric)
- Newlib 4.4.0.20231231, built with the soft-float options below, and the
  compiler-rt 18.1.8 source tree. [Newlib](https://sourceware.org/newlib/)
  [compiler-rt release](https://github.com/llvm/llvm-project/releases/tag/llvmorg-18.1.8)
- Your stock v2.35 update (`AZ_S926_V2.35_UP_20-01-2024.bin`), a full
  8 MiB SPI dump read from your receiver, and the `zip2006.exe` helper
  used by `s926fw.py`. These files and the game WAD stay local.

Run from the repository root. Put the toolchain and dependency sources
under `work/doomgeneric/.local` or override the paths in the commands.

```sh
deps="$PWD/work/doomgeneric/.local"
mkdir -p "$deps/tools" "$deps/build/newlib/scratch"
git clone https://github.com/ozkl/doomgeneric.git "$deps/upstream"
git -C "$deps/upstream" checkout e257a09527062bfb986b6e5e0780839b6cbd5b71
export CC="$deps/tools/mips32el--glibc--stable-2024.05-1/bin/mipsel-linux-gcc"

(
  cd "$deps/build/newlib"
  export TMPDIR="$PWD/scratch"
  CC_FOR_TARGET="$CC" \
  CFLAGS_FOR_TARGET="-Os -ffreestanding -mno-abicalls -fno-pic -fno-pie -G0 -msoft-float -ffunction-sections -fdata-sections" \
    "$deps/tools/newlib-4.4.0.20231231/configure" \
    --target=mipsel-unknown-elf --disable-multilib --disable-libgloss \
    --disable-newlib-supplied-syscalls --disable-newlib-io-float \
    --disable-newlib-io-long-double
  make -j4 all-target-newlib
)
```

## Build the flash image and matching ELF

```sh
bash work/doomgeneric/build_menu_image.sh \
  AZ_S926_V2.35_UP_20-01-2024.bin \
  W25Q64FV_az_america_s926.bin \
  work/doomgeneric/.local/build/menu
```

The script extracts the stock application, installs the menu loader and
Genius HID hooks, builds the ELF with the linked keyboard report address,
repacks the update, and splices it into your backup. Its outputs are:

| Output | Use |
|---|---|
| `DOOM.ELF` | Copy to the USB root. |
| `W25Q64FV_S926_DOOM_MENU.bin` | Full SPI image for a programmer. |
| `update.bin` | Intermediate update container used in the SPI build. |

The script defaults to the dependency paths above. It also accepts
`CC`, `CLANG`, `DOOMGENERIC_SOURCE`, `NEWLIB_SOURCE`, `NEWLIB_BUILD`,
`COMPILER_RT_SOURCE`, and `ZIP2006` environment overrides.
Intermediate files and build scratch space stay in the output directory.

Program only the full SPI image and keep the original dump for recovery.
Put the matching `DOOM.ELF` and your own `DOOM.WAD` in the USB root,
then select **Doom**. The shared firmware also has a **Wikipedia** menu
entry for an optional `WIKI.ELF`.

The Genius keyboard maps arrows, Enter, Escape, Space, and left Ctrl,
Shift, and Alt. When cold boot leaves the keyboard unresponsive, replug
the Genius receiver after the TV UI appears. Remote directional input
is also supported. Doom audio is currently disabled.

## Rebuild only the Doom ELF

Changing the engine alone does not require reflashing. For keyboard
support, set `S926_USB_KEYBOARD_CAPTURE` to the address printed by
`install_doom_keyboard.py` when building your firmware. Omit it for
a remote-only build.

```sh
S926_USB_KEYBOARD_CAPTURE=0x80a69278 \
  bash work/doomgeneric/build_freestanding.sh \
  "$deps/upstream" \
  "$deps/tools/newlib-4.4.0.20231231" \
  "$deps/build/newlib/mipsel-unknown-elf/newlib" \
  "$deps/tools/compiler-rt-18.1.8.src" \
  "$deps/build/engine"
cp "$deps/build/engine/doomgeneric-s926.elf" "$deps/build/engine/DOOM.ELF"
```

The address above is from the previously tested keyboard firmware.
Use the address from your own firmware build if it differs. Keep
the ELF's relocation records so the loader can move it at startup.
Optional flags include `S926_FPS_OSD=1` for the FPS counter and
`S926_UNSCALED_VIDEO=1` to draw at 320×200. The unscaled build
measured roughly 22 FPS on the receiver versus about 18 FPS at
640×400. The working presentation path still uses the stock commit.

See the [research report](../../S926_custom_code_report.md) for historical
probes and hardware measurements. The menu build does not require the
experimental network loader.
