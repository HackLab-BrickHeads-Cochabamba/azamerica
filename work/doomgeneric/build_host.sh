#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -ne 2 ]; then
    echo "Usage: $0 DOOMGENERIC_CHECKOUT OUTPUT_BUILD_DIRECTORY" >&2
    exit 2
fi

platform=$(cd "$(dirname "$0")" && pwd)
upstream=$(cd "$1/doomgeneric" && pwd)
mkdir -p "$2"
build=$(cd "$2" && pwd)
mkdir -p "$build/scratch"
export TMPDIR="$build/scratch"
compiler=${CC:-cc}
video_flags=(-DGFX_RGBA8888 -DDOOMGENERIC_RESX=320 -DDOOMGENERIC_RESY=200)
common_flags="-O2 -DNORMALUNIX -DLINUX -D_DEFAULT_SOURCE ${video_flags[*]}"

for file in s926_platform ram_wad host_smoke; do
    "$compiler" -O2 -Wall -Wextra -Werror -D_DEFAULT_SOURCE "${video_flags[@]}" \
        -I "$upstream" -c "$platform/$file.c" -o "$build/$file.o"
done

objects=$(make -s -C "$upstream" OBJDIR="$build" print)
objects=${objects#OBJS: }
for file in doomgeneric_xlib w_file w_file_stdc; do
    objects=${objects//"$build/$file.o"/}
done
make -C "$upstream" -j4 CC="$compiler" CFLAGS="$common_flags" \
    OBJDIR="$build" OBJS="$objects $build/s926_platform.o $build/ram_wad.o $build/host_smoke.o" \
    OUTPUT="$build/doomgeneric-s926-smoke" LIBS=-lm
