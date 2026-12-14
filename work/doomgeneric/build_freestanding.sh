#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 5 ] || [ -z "${CC:-}" ]; then
    echo "Usage: CC=/path/to/mipsel-gcc $0 DOOMGENERIC_CHECKOUT NEWLIB_SOURCE NEWLIB_TARGET_BUILD COMPILER_RT_SOURCE OUTPUT_DIRECTORY" >&2
    exit 2
fi

platform=$(cd "$(dirname "$0")" && pwd)
upstream=$(cd "$1/doomgeneric" && pwd)
newlib=$(cd "$2/newlib/libc/include" && pwd)
target=$(cd "$3" && pwd)
builtins=$(cd "$4/lib/builtins" && pwd)
mkdir -p "$5/scratch"
build=$(cd "$5" && pwd)
export TMPDIR="$build/scratch"
builtin=$("$CC" -print-file-name=include)
flags=(-Os -ffreestanding -fno-pie -fno-pic -mno-abicalls -msoft-float -G0
       -ffunction-sections -fdata-sections -nostdinc -isystem "$builtin"
       -isystem "$newlib" -isystem "$target"
       -DNORMALUNIX -DGFX_RGBA8888 -DDOOMGENERIC_RESX=320 -DDOOMGENERIC_RESY=200)

if [ -n "${S926_USB_KEYBOARD_CAPTURE:-}" ]; then
    flags+=("-DS926_USB_KEYBOARD_CAPTURE=$S926_USB_KEYBOARD_CAPTURE")
    if [ "${S926_USB_KEYBOARD_OSD:-0}" = 1 ]; then
        flags+=(-DS926_USB_KEYBOARD_OSD)
    fi
fi

if [ "${S926_FPS_OSD:-0}" = 1 ]; then
    flags+=(-DS926_FPS_OSD)
    if [ "${S926_FPS_PROFILE:-0}" = 1 ]; then
        flags+=(-DS926_FPS_PROFILE)
        if [ "${S926_COMMIT_TIMING:-0}" = 1 ]; then
            flags+=(-DS926_COMMIT_TIMING)
        fi
    fi
fi

if [ "${S926_UNSCALED_VIDEO:-0}" = 1 ]; then
    flags+=(-DS926_UNSCALED_VIDEO)
fi

if [ "${S926_DIRECT_SCANOUT:-0}" = 1 ]; then
    flags+=(-DS926_DIRECT_SCANOUT)
fi

objects=$(make -s -C "$upstream" OBJDIR="$build" print)
objects=${objects#OBJS: }
for file in doomgeneric_xlib w_file w_file_stdc; do
    objects=${objects//"$build/$file.o"/}
done
read -ra core <<<"$objects"
make -C "$upstream" -j6 CC="$CC" CFLAGS="${flags[*]}" OBJDIR="$build" "${core[@]}"

for file in s926_platform ram_wad s926_runtime; do
    "$CC" "${flags[@]}" -Wall -Wextra -Werror -I "$upstream" \
        -c "$platform/$file.c" -o "$build/$file.o"
done

runtime_objects=()
for file in adddf3 addsf3 ashldi3 divdf3 divdi3 divsf3 comparedf2 comparesf2 extendsfdf2 \
            fixdfdi fixsfsi fixunsdfdi fixunsdfsi floatdidf floatsisf floatunsidf fp_mode \
            lshrdi3 muldf3 mulsf3 subdf3 subsf3 truncdfsf2 udivdi3 udivmoddi4 umoddi3; do
    "$CC" "${flags[@]}" -c "$builtins/$file.c" -o "$build/rt_$file.o"
    runtime_objects+=("$build/rt_$file.o")
done

"$CC" "${flags[@]}" -c "$platform/s926_entry.s" -o "$build/s926_entry.o"

"$CC" -msoft-float -mno-abicalls -nostdlib -static -no-pie \
    -Wl,--defsym=s926_load_base="${LOAD_BASE:-0x01000000}" \
    -Wl,-T,"$platform/s926_runtime.ld" \
    -Wl,--gc-sections -Wl,--emit-relocs \
    -Wl,-Map,"$build/doomgeneric-s926.map" \
    -o "$build/doomgeneric-s926.elf" "${core[@]}" \
    "$build/s926_entry.o" "$build/s926_platform.o" "$build/ram_wad.o" "$build/s926_runtime.o" \
    "${runtime_objects[@]}" \
    -Wl,--start-group "$target/libc.a" "$target/libm.a" -Wl,--end-group
