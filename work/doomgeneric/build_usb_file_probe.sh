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
flags=(-Os -mips32 -msoft-float -mno-abicalls -fno-pic -fno-pie -G0
       -ffreestanding -fno-builtin -fno-stack-protector -fno-unwind-tables
       -fno-zero-initialized-in-bss \
       -fno-asynchronous-unwind-tables -ffunction-sections -fdata-sections
       -Wall -Wextra -Werror)

"$CC" "${flags[@]}" -c "$source_dir/usb_file_probe.c" \
    -o "$output_dir/usb_file_probe.o"
"$CC" -msoft-float -mno-abicalls -nostdlib -static -no-pie \
    -Wl,-T,"$source_dir/usb_payload.ld" -Wl,--gc-sections \
    -Wl,--build-id=none -o "$output_dir/usb_file_probe.elf" \
    "$output_dir/usb_file_probe.o"
"${OBJCOPY:-llvm-objcopy}" -O binary --only-section=.text \
    "$output_dir/usb_file_probe.elf" "$output_dir/usb_file_probe.bin"
size=$(wc -c < "$output_dir/usb_file_probe.bin")
if [ "$size" -gt 4448 ]; then
    echo "USB file probe is $size bytes, above the v28 slot limit of 4448" >&2
    exit 1
fi
printf 'USB file probe: %s bytes of 4448\n' "$size"
