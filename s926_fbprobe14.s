# s926_fbprobe14.s - is one of the "+0x70" buffers really the canvas our text
# lands in?  Paint a band, then read it back and count what survived.
#
# What FBPROBE13 proved (fbout5.txt):
#   A = object+0x60 = 0x00000000          <- zero at text time in Antenna Setting
#   B = object+0x70 = 0xA71E1440 / 0xA704C420 (rotates)
#   The painted band at rows 420-425 in +0x70 was not visible, the OSD line was.
#
# The two B values differ by 0x195020 = 720*576*4 + 0x20, i.e. exactly one
# 32bpp 720x576 frame plus 32 bytes of padding: a two-buffer ping-pong.  A = 0
# means +0x60 is not the drawing base for this screen; the 0xA6EB73E0 that
# FBPROBE12 caught there was a transient fill target, not a permanent buffer.
#
# So the open question is not "what are these pointers" (a ping-pong pair) but
# "does the text renderer write into them".  This probe answers that with the
# only test that cannot be fooled by a repaint: write, wait, read back.
#
#   every text call whose counter%16 != 8:
#       fill rows 200..215 (full width, 0xB40 pitch) with 0xFF00FF00 in all
#       three candidates: +0x70, +0x70 - 0x195020, +0x70 + 0x195020
#   every text call whose counter%16 == 8:
#       count the words that are still 0xFF00FF00 and print
#           y=300:  C: cccccccc cccccccc cccccccc   (16*720 = 00002D00 = intact)
#           y=322:  P: pppppppp pppppppp pppppppp   (the three bases)
#       A candidate that is not a 4-aligned KSEG1 pointer prints 00000000 and
#       its count prints BAD0BAD0.
#
# Reading the result:
#   * a green band at y~200 on the TV and counts near 00002D00
#         -> that candidate is both writable and on screen: canvas found.
#   * counts near 00002D00 but no band
#         -> nothing repainted it, so it is simply not a displayed buffer.
#   * counts far below 00002D00
#         -> the app draws into that candidate (it overwrote the band); the
#            band was invisible only because it was repainted, which is also
#            the explanation for the missing rows 420-425 in FBPROBE13.
#   * BAD0BAD0 in all three
#         -> +0x70 is not a usable base on this screen at all.
#
# No UART: FBPROBE13 wrote "FB13 c=..." through 0xBD1001C4 with the stage-1
# register pair and nothing appeared, while the OSD text did.  The 8 MB app
# image contains no reference to 0xBD100000 (byte scan for lui 0xbd10 gives
# four hits, two in the register dump at 0x803D3F9C, two in RAM structures),
# so the late-console path is not the boot UART.  The OSD is the working
# channel and this probe uses only the OSD.
#
# Hook: 0x8064F0A8, cave 0x80A68000, frame 0x50 (outgoing text args stay at
# sp+0x10..0x18, saved s0..s6 at 0x1C..0x34, fp 0x38, ra 0x3C).
#
# Build:
#   llvm-mc -triple=mipsel -mcpu=mips32 -filetype=obj s926_fbprobe14.s -o s926_fbprobe14.o
#   llvm-objcopy -O binary --only-section=.text s926_fbprobe14.o s926_fbprobe14.bin
#   python3 s926fw.py --zip2006 zip2006.exe hook \
#       AZ_S926_V2.35_UP_20-01-2024.bin work/v235_app.bin s926_fbprobe14.bin \
#       AZ_S926_V2.35_fbprobe14.bin --at 0x8064F0A8 --cave 0x80A68000
#   python3 s926fw.py spi W25Q64FV_az_america_s926.bin \
#       AZ_S926_V2.35_fbprobe14.bin W25Q64FV_az_america_s926_FBPROBE14.bin

    .set noreorder
    .set noat
    .text
    .globl _start

_start:
    addiu   $sp, $sp, -0x50
    sw      $a0, 0x00($sp)
    sw      $a1, 0x04($sp)
    sw      $a2, 0x08($sp)
    sw      $a3, 0x0C($sp)
    # 0x10..0x18: outgoing arguments for the text API - must stay free
    sw      $s0, 0x1C($sp)
    sw      $s1, 0x20($sp)
    sw      $s2, 0x24($sp)
    sw      $s3, 0x28($sp)
    sw      $s4, 0x2C($sp)
    sw      $s5, 0x30($sp)
    sw      $s6, 0x34($sp)
    sw      $fp, 0x38($sp)
    sw      $ra, 0x3C($sp)

    bal     base
    nop
base:
    move    $s0, $ra                    # payload base

    addiu   $s4, $s0, state-base
    lw      $t1, 0($s4)                 # re-entry guard
    bne     $t1, $zero, restore
    nop
    addiu   $t1, $zero, 2
    sw      $t1, 0($s4)

    lw      $s5, 4($s4)                 # text-call counter
    addiu   $s5, $s5, 1
    sw      $s5, 4($s4)

    lui     $t0, 0x80a0
    lw      $t0, -0x254($t0)            # 0x809FFDAC engine ready
    addiu   $t1, $zero, 1
    bne     $t0, $t1, unlock
    nop

    lui     $fp, 0xff00                 # band colour 0xFF00FF00
    ori     $fp, $fp, 0xff00

    # ---- candidate list: +0x70, -0x195020, +0x195020 -----------------------
    addiu   $t4, $s0, cands-base
    sw      $zero, 0($t4)
    sw      $zero, 4($t4)
    sw      $zero, 8($t4)

    lui     $t0, 0x80a0
    lw      $t1, 0x5034($t0)            # 0x80A05034 surface handle
    beqz    $t1, nocand
    nop
    sll     $t2, $t1, 4
    srl     $t2, $t2, 4
    beqz    $t2, nocand
    nop
    lui     $t3, 0x8000
    or      $s6, $t2, $t3               # object = 0x80000000 | handle
    beqz    $s6, nocand
    nop

    lw      $s1, 0x70($s6)              # the rotating base
    beqz    $s1, nocand
    nop
    lui     $t2, 0x0019                 # 0x195020 = one frame + 0x20
    ori     $t2, $t2, 0x5020
    subu    $s2, $s1, $t2
    addu    $s3, $s1, $t2

    move    $a0, $s1
    addiu   $t9, $s0, ckptr-base
    jalr    $t9
    nop
    sw      $v0, 0($t4)
    move    $a0, $s2
    addiu   $t9, $s0, ckptr-base
    jalr    $t9
    nop
    sw      $v0, 4($t4)
    move    $a0, $s3
    addiu   $t9, $s0, ckptr-base
    jalr    $t9
    nop
    sw      $v0, 8($t4)

nocand:
    # ---- paint phase, every call except the read-back call ----------------
    andi    $t0, $s5, 15
    addiu   $t1, $zero, 8
    beq     $t0, $t1, countphase
    nop

    addiu   $s2, $s0, cands-base
    addiu   $s3, $zero, 3
pp_loop:
    lw      $a0, 0($s2)
    beqz    $a0, pp_next
    nop
    move    $a1, $fp
    addiu   $a2, $zero, 200             # first row
    addiu   $a3, $zero, 16              # rows
    addiu   $t9, $s0, fill_rect-base
    jalr    $t9
    nop
pp_next:
    addiu   $s2, $s2, 4
    addiu   $s3, $s3, -1
    bne     $s3, $zero, pp_loop
    nop
    b       unlock
    nop

countphase:
    addiu   $s1, $s0, results-base
    addiu   $s2, $s0, cands-base
    addiu   $s3, $zero, 3
cp_loop:
    lw      $a0, 0($s2)
    beqz    $a0, cp_bad
    nop
    move    $a1, $fp
    addiu   $a2, $zero, 200
    addiu   $a3, $zero, 16
    addiu   $t9, $s0, count_rect-base
    jalr    $t9
    nop
    b       cp_store
    nop
cp_bad:
    lui     $v0, 0xbad0
    ori     $v0, $v0, 0xbad0
cp_store:
    sw      $v0, 0($s1)
    addiu   $s1, $s1, 4
    addiu   $s2, $s2, 4
    addiu   $s3, $s3, -1
    bne     $s3, $zero, cp_loop
    nop

    addiu   $a0, $s0, line1-base
    addiu   $a1, $zero, 0x43            # 'C'
    addiu   $a2, $s0, results-base
    addiu   $t9, $s0, fmtline-base
    jalr    $t9
    nop

    addiu   $a0, $zero, 0x0a            # x = 10
    addiu   $a1, $zero, 300             # y = 300 (below the page header)
    addiu   $a2, $s0, line1-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

    addiu   $a0, $s0, line2-base
    addiu   $a1, $zero, 0x50            # 'P'
    addiu   $a2, $s0, cands-base
    addiu   $t9, $s0, fmtline-base
    jalr    $t9
    nop

    addiu   $a0, $zero, 0x0a
    addiu   $a1, $zero, 322
    addiu   $a2, $s0, line2-base
    move    $a3, $zero
    addiu   $t0, $zero, -1
    sw      $t0, 0x10($sp)
    addiu   $t0, $zero, 1
    sw      $t0, 0x14($sp)
    sw      $t0, 0x18($sp)
    jal     0x8064f0a8
    nop

unlock:
    sw      $zero, 0($s4)

restore:
    lw      $a0, 0x00($sp)
    lw      $a1, 0x04($sp)
    lw      $a2, 0x08($sp)
    lw      $a3, 0x0C($sp)
    lw      $s0, 0x1C($sp)
    lw      $s1, 0x20($sp)
    lw      $s2, 0x24($sp)
    lw      $s3, 0x28($sp)
    lw      $s4, 0x2C($sp)
    lw      $s5, 0x30($sp)
    lw      $s6, 0x34($sp)
    lw      $fp, 0x38($sp)
    lw      $ra, 0x3C($sp)
    addiu   $sp, $sp, 0x50

    addiu   $sp, $sp, -0x28             # replay the original prologue
    lw      $t0, 0x38($sp)
    lw      $v1, 0x3c($sp)
    lw      $v0, 0x40($sp)
    j       0x8064f0b8
    nop

# ---------------------------------------------------------------------------
# ckptr: a0 = pointer, v0 = pointer if 4-aligned KSEG1, else 0.
ckptr:
    srl     $t0, $a0, 28
    addiu   $t1, $zero, 0xa
    bne     $t0, $t1, ck_bad
    nop
    andi    $t0, $a0, 3
    bnez    $t0, ck_bad
    nop
    move    $v0, $a0
    jr      $ra
    nop
ck_bad:
    move    $v0, $zero
    jr      $ra
    nop

# fill_rect: a0 = base, a1 = colour, a2 = first row, a3 = row count, full width.
# Pitch 0xB40 = 720 * 4 (frame stride measured from the +0x70 pair).
fill_rect:
    addiu   $t5, $zero, 0x0b40
    multu   $a2, $t5
    mflo    $t6
    addu    $t6, $a0, $t6
    move    $t7, $a3
fr_row:
    move    $t9, $t6
    addiu   $t4, $zero, 720
fr_px:
    sw      $a1, 0($t9)
    addiu   $t9, $t9, 4
    addiu   $t4, $t4, -1
    bne     $t4, $zero, fr_px
    nop
    addu    $t6, $t6, $t5
    addiu   $t7, $t7, -1
    bne     $t7, $zero, fr_row
    nop
    jr      $ra
    nop

# count_rect: a0 = base, a1 = colour, a2 = first row, a3 = rows -> v0 = matches.
count_rect:
    move    $v0, $zero
    addiu   $t5, $zero, 0x0b40
    multu   $a2, $t5
    mflo    $t6
    addu    $t6, $a0, $t6
    move    $t7, $a3
cr_row:
    move    $t9, $t6
    addiu   $t4, $zero, 720
cr_px:
    lw      $t3, 0($t9)
    bne     $t3, $a1, cr_next
    nop
    addiu   $v0, $v0, 1
cr_next:
    addiu   $t9, $t9, 4
    addiu   $t4, $t4, -1
    bne     $t4, $zero, cr_px
    nop
    addu    $t6, $t6, $t5
    addiu   $t7, $t7, -1
    bne     $t7, $zero, cr_row
    nop
    jr      $ra
    nop

# fmtline: a0 = destination (32 bytes), a1 = letter, a2 = three values.
# ""X: hhhhhhhh hhhhhhhh hhhhhhhh"", NUL terminated.
fmtline:
    addiu   $sp, $sp, -0x20
    sw      $s1, 0x08($sp)
    sw      $s2, 0x0C($sp)
    sw      $s3, 0x10($sp)
    sw      $ra, 0x14($sp)
    move    $s1, $a0
    sb      $a1, 0($s1)
    addiu   $t0, $zero, 0x3a            # ':'
    sb      $t0, 1($s1)
    addiu   $t0, $zero, 0x20            # ' '
    sb      $t0, 2($s1)
    addiu   $s1, $s1, 3
    move    $s2, $a2
    addiu   $s3, $zero, 3
fl_loop:
    lw      $a1, 0($s2)
    move    $a0, $s1
    addiu   $a2, $zero, 8
    addiu   $t9, $s0, hexn-base
    jalr    $t9
    nop
    addiu   $t0, $zero, 0x20
    sb      $t0, 8($s1)
    addiu   $s1, $s1, 9
    addiu   $s2, $s2, 4
    addiu   $s3, $s3, -1
    bne     $s3, $zero, fl_loop
    nop
    sb      $zero, -1($s1)              # drop the trailing space
    lw      $ra, 0x14($sp)
    lw      $s3, 0x10($sp)
    lw      $s2, 0x0C($sp)
    lw      $s1, 0x08($sp)
    addiu   $sp, $sp, 0x20
    jr      $ra
    nop

# hexn: a0 = write cursor, a1 = value, a2 = digits (memory, not UART).
hexn:
    addu    $t3, $a0, $a2
hloop:
    addiu   $t3, $t3, -1
    andi    $t2, $a1, 0x0f
    sltiu   $t4, $t2, 10
    bne     $t4, $zero, hdig
    nop
    addiu   $t2, $t2, 0x37
    b       hput
    nop
hdig:
    addiu   $t2, $t2, 0x30
hput:
    sb      $t2, 0($t3)
    srl     $a1, $a1, 4
    bne     $t3, $a0, hloop
    nop
    jr      $ra
    nop

    .align 2
state:
    .word   0                           # +0 guard (0 idle, 2 drawing)
    .word   0                           # +4 text-call counter
cands:
    .space  12                          # three candidate bases
results:
    .space  12                          # three match counts
line1:
    .space  40
line2:
    .space  40
