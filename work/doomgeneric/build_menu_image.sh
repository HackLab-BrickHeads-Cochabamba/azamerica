#!/usr/bin/env bash
# Build the menu firmware and the matching keyboard-enabled Doom engine.
set -euo pipefail

if [ "$#" -ne 3 ]; then
    echo "Usage: $0 STOCK_UPDATE.bin STOCK_SPI.bin OUTPUT_DIRECTORY" >&2
    exit 2
fi

source_dir=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$source_dir/../.." && pwd)
deps="$source_dir/.local"
stock_update=$(realpath -e "$1")
stock_spi=$(realpath -e "$2")
mkdir -p "$3"
out=$(cd "$3" && pwd)
mkdir -p "$out/scratch"
export TMPDIR="$out/scratch"
: "${CC:=$deps/tools/mips32el--glibc--stable-2024.05-1/bin/mipsel-linux-gcc}"
: "${CLANG:=clang}"
: "${DOOMGENERIC_SOURCE:=$deps/upstream}"
: "${NEWLIB_SOURCE:=$deps/tools/newlib-4.4.0.20231231}"
: "${NEWLIB_BUILD:=$deps/build/newlib/mipsel-unknown-elf/newlib}"
: "${COMPILER_RT_SOURCE:=$deps/tools/compiler-rt-18.1.8.src}"
: "${ZIP2006:=$root/zip2006.exe}"
export CC

fw=(python3 "$root/s926fw.py" --zip2006 "$ZIP2006")
"${fw[@]}" unpack "$stock_update" "$out/stock"

DOOM_MENU_ENTRY=1 bash "$source_dir/build_usb_doom_loader.sh" "$source_dir" "$out/loader"
python3 "$source_dir/patch_menu.py" "$out/stock/app.bin" \
    "$out/loader/usb_doom_loader.bin" "$out/menu-app.bin"

"$CLANG" --target=mipsel-none-elf -march=mips32 -mno-abicalls -fno-pic -G0 \
    -Os -ffreestanding -ffunction-sections -fdata-sections \
    -c "$source_dir/usb_keyboard_probe.c" -o "$out/keyboard.o"
linker=$("$CC" -print-prog-name=ld)
"$linker" --gc-sections -u keyboard_detach -e keyboard_attach \
    --defsym=doom_load_address=0x80a68ae0 \
    --defsym='keyboard_end=ADDR(.bss)+SIZEOF(.bss)' \
    -T "$source_dir/usb_payload.ld" "$out/keyboard.o" -o "$out/keyboard.elf"
python3 "$source_dir/install_doom_keyboard.py" "$out/menu-app.bin" \
    "$out/keyboard.elf" "$out/app.bin"

capture=$(llvm-nm "$out/keyboard.elf" | awk '$3 == "s926_keyboard_capture" {print "0x" $1}')
if [ -z "$capture" ]; then
    echo "Unable to find the keyboard report address" >&2
    exit 1
fi
S926_USB_KEYBOARD_CAPTURE="$capture" bash "$source_dir/build_freestanding.sh" \
    "$DOOMGENERIC_SOURCE" "$NEWLIB_SOURCE" "$NEWLIB_BUILD" \
    "$COMPILER_RT_SOURCE" "$out/engine"
cp "$out/engine/doomgeneric-s926.elf" "$out/DOOM.ELF"

"${fw[@]}" repack "$stock_update" "$out/app.bin" "$out/update.bin"
"${fw[@]}" spi "$stock_spi" "$out/update.bin" "$out/W25Q64FV_S926_DOOM_MENU.bin"
