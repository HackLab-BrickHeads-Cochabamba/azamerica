#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ] || [ -z "${CC:-}" ]; then
    echo "Usage: CC=/path/to/mipsel-gcc $0 SOURCE_DIRECTORY OUTPUT_DIRECTORY" >&2
    exit 2
fi

source_dir=$(cd "$1" && pwd)
output_dir=$(mkdir -p "$2" && cd "$2" && pwd)
export TMPDIR="$output_dir/scratch"
mkdir -p "$TMPDIR"
flags=(-Oz -mips32 -msoft-float -mno-abicalls -fno-pic -fno-pie -G0
       -ffreestanding -fno-builtin -fno-stack-protector -fno-unwind-tables
       -fno-zero-initialized-in-bss -fno-asynchronous-unwind-tables
       -ffunction-sections -fdata-sections -Wall -Wextra -Werror)

link_flags=()
if [ "${FBA_NETWORK_ENTRY:-0}" = 1 ]; then
    flags+=(-DFBA_NETWORK_ENTRY)
fi
if [ "${DOOM_MENU_ENTRY:-0}" = 1 ]; then
    flags+=(-DDOOM_MENU_ENTRY)
    link_flags+=(-Wl,--defsym,doom_load_address=0x80A67730)
fi

"$CC" "${flags[@]}" -c "$source_dir/usb_doom_loader.c" \
    -o "$output_dir/usb_doom_loader.o"
"$CC" -msoft-float -mno-abicalls -nostdlib -static -no-pie \
    "${link_flags[@]}" -Wl,-T,"$source_dir/usb_payload.ld" -Wl,--gc-sections \
    -Wl,--build-id=none -Wl,-Map,"$output_dir/usb_doom_loader.map" \
    -o "$output_dir/usb_doom_loader.elf" "$output_dir/usb_doom_loader.o"
"${OBJCOPY:-llvm-objcopy}" -O binary --only-section=.text \
    "$output_dir/usb_doom_loader.elf" "$output_dir/usb_doom_loader.bin"
size=$(wc -c < "$output_dir/usb_doom_loader.bin")
if [ "$size" -gt 4448 ]; then
    echo "USB Doom loader is $size bytes, above the v28 slot limit of 4448" >&2
    exit 1
fi
printf 'USB Doom loader: %s bytes of 4448\n' "$size"
