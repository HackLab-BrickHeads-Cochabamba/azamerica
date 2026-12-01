# s926_fbprobe.s - find the OSD/framebuffer registers and paint a test pattern.
#
# BROKEN - DO NOT FLASH.  This source calls its own helpers with `jal label`,
# which the assembler encodes as a section offset; at runtime the jump lands at
# 0x80000xxx instead of the cave and the receiver freezes on the first text
# draw.  See "Second hardware run" in S926_custom_code_report.md section 9.15;
# s926_fbprobe2.s is the fixed, screen-text version.
#
# Hook target: 0x8064F0A8, the OSD single-line text API (same hook point as
# s926_screen.s), cave 0x80964300.  The hook replaces the first four
# instructions with `j <payload>` and this payload replays them before jumping
# back to 0x8064F0B8, so stock behaviour is unchanged.
#
# Why the text API: it is only called while the UI is drawing menus, i.e. after
# the display engine and the software surface exist.  Its 21 call sites are all
# in the menu renderer, so the probe only runs on the pages that draw text
# (Antenna Setting, USALS, Patch Menu, Priority List) - open one of those.
#
# On the first text draw it does both things at once, then repaints every 8th
# call:
#
#   1. Dumps 0xBE180000..0xBE1801FC (128 words), the display engine block, to
#      the app's own console with the eCos diag_printf at 0x8075BC68.  Any
#      register holding a RAM address is a candidate OSD plane base; the
#      registers next to it give stride/format.  This part is READ ONLY and
#      four words per line, so offsets are implied by order (line 0 = 0x000).
#
#   2. Prints the app's drawing surface, which is the buffer the vendor UI
#      itself renders into:
#
#          0x80A05034        surface handle (low 28 bits = physical address)
#          0x415D38          region tag: `jr $ra / lui $2,0x8000`, so the object
#                            address is 0x80000000 | (handle & 0x0FFFFFFF)
#          object + 0x4C     width  (halfword; 720 for the UI)
#          object + 0x4E     height (halfword; 576)
#          object + 0x50     pixel format index (0..13, dispatched through the
#                            table at 0x808F11C0 by 0x8046D8C0)
#          object + 0x5C     palette / second buffer
#          object + 0x60     pixel buffer base (0x8046DAF0 fills rows here)
#          object + 0x8C     format class 1..3 (1 = the 32bpp memcpy path)
#
#      Line "SF <handle> <object> <pixel base>" reports the three values that
#      matter, then "S000: ..." dumps the first 32 object words.
#
#   3. Paints 4 rows of colour bars at row 64 of that pixel buffer, directly,
#      with no calls into the graphics library.  Row 64 is used instead of row
#      0 because the TV overscans the top of the OSD area (the GPIO table at
#      y=80..248 was visible, row 0 was not).  The pitch is taken from the
#      surface width (+0x4C) times 4 bytes.  "PB <base>" is printed once.
#
# The paint is guarded: it only runs when the handle is a plausible physical
# pointer (< 0x10000000) and the pixel base at +0x60 is 4-byte aligned inside
# KSEG0 (0x80000000..0x8FFFFFFF).  Anything unexpected and the probe only
# prints, never writes.
#
# Output over the same UART as the boot log (115200 8N1):
#
#   FBPROBE
#   R...  (32 lines, 4 words each, wrapping at the 128-word block)
#   SF <handle> <object> <pixel base>
#   S...  (8 lines, 4 words each)
#   PB <pixel base>
#   FBEND
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe.s -o s926_fbprobe.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe.o s926_fbprobe.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe.bin \
#       AZ_S926_V2.35_fbprobe.bin --at 0x8064F0A8 --cave 0x80964300
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe.bin W25Q64FV_az_america_s926_FBPROBE.bin

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x30
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    sw      $ra, 0x2C($sp)
    sw      $s0, 0x28($sp)
    sw      $s1, 0x24($sp)
    sw      $s2, 0x20($sp)
    sw      $s3, 0x1C($sp)
    sw      $s4, 0x18($sp)

    bal     base
    nop
base:
    move    $s0, $ra                # s0 = payload base
    addiu   $s4, $s0, state-base

    lw      $t0, 0($s4)
    addiu   $t0, $t0, 1
    sw      $t0, 0($s4)

    addiu   $t1, $zero, 1
    bne     $t0, $t1, pcheck
    nop
    jal     dump
    nop
    jal     paint
    nop
    b       restore
    nop

pcheck:
    andi    $t1, $t0, 7
    bne     $t1, $zero, restore     # repaint every 8th call
    nop
    jal     paint
    nop

restore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $ra, 0x2C($sp)
    lw      $s0, 0x28($sp)
    lw      $s1, 0x24($sp)
    lw      $s2, 0x20($sp)
    lw      $s3, 0x1C($sp)
    lw      $s4, 0x18($sp)
    addiu   $sp, $sp, 0x30

    addiu   $sp, $sp, -0x28         # replay the four overwritten instructions
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3C($sp)
    lw      $v0, 0x40($sp)
    j       0x8064F0B8
    nop

# ---------------------------------------------------------------------------
# pstr: a0 = NUL-terminated string, printed with "%s\r\n"
# ---------------------------------------------------------------------------
pstr:
    addiu   $sp, $sp, -0x18
    sw      $ra, 0x10($sp)
    move    $a1, $a0
    addiu   $a0, $s0, fmts-base
    jal     0x8075BC68
    nop
    lw      $ra, 0x10($sp)
    jr      $ra
    addiu   $sp, $sp, 0x18

# ---------------------------------------------------------------------------
# dumpblock: a0 = word base, a1 = word count; prints four words per line
# ---------------------------------------------------------------------------
dumpblock:
    addiu   $sp, $sp, -0x28
    sw      $ra, 0x24($sp)
    sw      $s1, 0x20($sp)
    sw      $s2, 0x1C($sp)
    sw      $s3, 0x18($sp)
    move    $s1, $a0
    move    $s2, $a1
    move    $s3, $zero

dline:
    sll     $t0, $s3, 2
    addu    $t0, $s1, $t0
    lw      $a1, 0($t0)
    lw      $a2, 4($t0)
    lw      $a3, 8($t0)
    lw      $t1, 12($t0)
    sw      $t1, 0x10($sp)          # fourth vararg
    addiu   $a0, $s0, fmt4-base
    jal     0x8075BC68
    nop
    addiu   $s3, $s3, 4
    sltu    $t0, $s3, $s2
    bne     $t0, $zero, dline
    nop

    lw      $s3, 0x18($sp)
    lw      $s2, 0x1C($sp)
    lw      $s1, 0x20($sp)
    lw      $ra, 0x24($sp)
    jr      $ra
    addiu   $sp, $sp, 0x28

# ---------------------------------------------------------------------------
# dump: one-shot register + surface report
# ---------------------------------------------------------------------------
dump:
    addiu   $sp, $sp, -0x28
    sw      $ra, 0x24($sp)
    sw      $s4, 0x20($sp)
    sw      $s5, 0x1C($sp)
    sw      $s6, 0x18($sp)

    addiu   $a0, $s0, hdr-base
    jal     pstr
    nop

    lui     $a0, 0xbe18             # display engine block
    addiu   $a1, $zero, 128
    jal     dumpblock
    nop

    lui     $t0, 0x80a0
    lw      $s5, 0x5034($t0)        # surface handle

    lui     $t1, 0x0fff
    ori     $t1, $t1, 0xffff
    and     $s6, $s5, $t1
    lui     $t1, 0x8000
    or      $s6, $s6, $t1           # object = 0x80000000 | (handle & 0x0fffffff)

    lui     $t1, 0x1000             # only if handle looks physical
    sltu    $t2, $s5, $t1
    beq     $t2, $zero, dump_bad
    nop
    addiu   $t1, $zero, -1
    beq     $s5, $t1, dump_bad
    nop
    lw      $s3, 0x60($s6)          # pixel buffer base

    addiu   $a0, $s0, fmtsf-base
    move    $a1, $s5
    move    $a2, $s6
    move    $a3, $s3
    jal     0x8075BC68
    nop

    move    $a0, $s6
    addiu   $a1, $zero, 32
    jal     dumpblock
    nop
    b       dump_end
    nop

dump_bad:
    addiu   $a0, $s0, hdrbad-base
    jal     pstr
    nop

dump_end:
    addiu   $a0, $s0, endmsg-base
    jal     pstr
    nop

    lw      $s6, 0x18($sp)
    lw      $s5, 0x1C($sp)
    lw      $s4, 0x20($sp)
    lw      $ra, 0x24($sp)
    jr      $ra
    addiu   $sp, $sp, 0x28

# ---------------------------------------------------------------------------
# paint: colour bars at row 64 of the surface's pixel buffer
# ---------------------------------------------------------------------------
paint:
    addiu   $sp, $sp, -0x20
    sw      $ra, 0x1C($sp)
    sw      $s1, 0x18($sp)
    sw      $s2, 0x14($sp)
    sw      $s4, 0x10($sp)

    lui     $t0, 0x80a0
    lw      $t0, 0x5034($t0)
    lui     $t1, 0x1000
    sltu    $t2, $t0, $t1
    beq     $t2, $zero, pout        # not a physical handle
    nop
    lui     $t1, 0x0fff
    ori     $t1, $t1, 0xffff
    and     $t0, $t0, $t1
    lui     $t1, 0x8000
    or      $t0, $t0, $t1
    lw      $s1, 0x60($t0)          # pixel buffer
    lui     $t1, 0x8000
    sltu    $t2, $s1, $t1
    bne     $t2, $zero, pout        # below KSEG0
    nop
    lui     $t1, 0x9000
    sltu    $t2, $s1, $t1
    beq     $t2, $zero, pout        # above KSEG0
    nop
    andi    $t2, $s1, 3
    bne     $t2, $zero, pout        # unaligned
    nop

    lhu     $t6, 0x4C($t0)          # width, 720
    sll     $t6, $t6, 2             # pitch = width * 4 (32bpp)
    sll     $t3, $t6, 6             # pitch * 64  -> row 64
    addu    $s1, $s1, $t3           # start at row 64 (row 0 is overscanned)

    move    $s2, $zero
ploop:
    srl     $t0, $s2, 4
    andi    $t0, $t0, 3
    sll     $t0, $t0, 2
    addiu   $t1, $s0, colors-base
    addu    $t1, $t1, $t0
    lw      $t2, 0($t1)
    sll     $t0, $s2, 2
    addu    $t0, $s1, $t0
    sw      $t2, 0($t0)
    addiu   $s2, $s2, 1
    sltiu   $t0, $s2, 2880          # four rows of 720
    bne     $t0, $zero, ploop
    nop

    addiu   $t0, $s0, painted-base  # report the address once
    lw      $t1, 0($t0)
    bne     $t1, $zero, pout
    nop
    addiu   $t1, $zero, 1
    sw      $t1, 0($t0)

    addiu   $a0, $s0, fmtpb-base
    move    $a1, $s1
    jal     0x8075BC68
    nop

pout:
    lw      $s4, 0x10($sp)
    lw      $s2, 0x14($sp)
    lw      $s1, 0x18($sp)
    lw      $ra, 0x1C($sp)
    jr      $ra
    addiu   $sp, $sp, 0x20

# ---------------------------------------------------------------------------
    .align  2
state:
    .word   0
painted:
    .word   0
colors:
    .word   0x00ff0000              # red
    .word   0x0000ff00              # green
    .word   0x000000ff              # blue
    .word   0x00ffffff              # white
hdr:
    .asciz  "FBPROBE"
hdrbad:
    .asciz  "SF BAD"
endmsg:
    .asciz  "FBEND"
fmts:
    .asciz  "%s\r\n"
fmt4:
    .asciz  "%08x %08x %08x %08x\r\n"
fmtsf:
    .asciz  "SF %08x %08x %08x\r\n"
fmtpb:
    .asciz  "PB %08x\r\n"
